#!/usr/bin/env python3
"""依序跑完一個階段的所有測試組合。中斷後用同樣的參數再執行一次，會從沒做完的地方繼續。

  bench/run-suite.py --run <run-id> --phase <階段> [--reps N] [--duration 秒] [--dry-run]

- 每一輪（rep）都把順序打亂，避免時間漂移只影響某些情境；亂數種子由 run-id 決定，可以重現。
- 作廢或失敗的結果改名保留（.void1、.fail1…），最多重測 4 次。
"""
import argparse
import json
import pathlib
import random
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOCAL = [("host", "rootful"), ("host", "rootless"), ("bridge", "rootful"), ("bridge", "rootless"),
         ("bridge-j", "rootful"), ("bridge-j", "rootless"), ("pasta", "rootless"),
         ("macvlan", "rootful"), ("ipvlan", "rootful")]
# rootless 的 x-bridge-j 不經過 bridge，和 x-bridge 是同一條路徑，不重複測
CROSS = [("x-host", "rootful"), ("x-host", "rootless"), ("x-bridge", "rootful"), ("x-bridge", "rootless"),
         ("x-bridge-j", "rootful"), ("x-pasta", "rootless"), ("x-macvlan", "rootful")]


def t(test, streams=1, size=0, rate=0, fwd="0"):
    """fwd：rootless 轉送程式可用的 CPU。"""
    return {"test": test, "streams": streams, "size": size, "rate": rate, "fwd": fwd}


SWEEP = (
    [t("tcp_stream", n, 16384) for n in (1, 2, 4)] + [t("tcp_stream", 1, s) for s in (64, 1024, 65536, 131072)]
    + [t("tcp_rr", 1, s) for s in (1, 1024, 16384)] + [t("tcp_rr", 4, 1)]
    + [t("tcp_crr", n, 1) for n in (1, 4)] + [t("udp_rr", 1, 1)]
    + [t("iperf_tcp", rate=r) for r in (0, 1, 3)] + [t("iperf_udp", rate=r) for r in (0, 0.2, 0.5, 1, 3)]
    + [t("sockperf", size=64, rate=r) for r in (10000, 50000, 100000)] + [t("rrul")]
)
KEY = [t("tcp_stream", 1, 16384), t("iperf_tcp"), t("tcp_rr", 1, 1), t("sockperf", size=64, rate=10000)]
# 轉送程式放哪裡：只用 CPU 0、CPU 0 和 3、不限制
FWD = [{**c, "fwd": f} for f in ("0", "0,3", "0-3") for c in (KEY[0], KEY[2], KEY[3])]
# 正式測量：同樣的負載，經過轉送程式的情境再加測「不限制 CPU」
FORMAL = [t("tcp_stream", 1, 131072), t("tcp_stream", 1, 16384), t("tcp_stream", 1, 1024),
          t("tcp_rr", 1, 1), t("tcp_crr", 1, 1),
          t("iperf_tcp", rate=3), t("sockperf", size=64, rate=50000), t("rrul")]
FORMAL += [{**c, "fwd": "0-3"} for c in FORMAL]
PHASES = {   # 階段: (情境, 測項, 預設重複次數, 預設秒數)
    "p4": ([("host", "rootful"), ("bridge-j", "rootful"), ("x-host", "rootful")], KEY, 10, 10),
    "p4-fwd": ([("pasta", "rootless"), ("x-pasta", "rootless"), ("x-bridge", "rootless")], FWD, 5, 10),
    # host-b 重開機換 kernel 後，重測用到它的部分；netperf 用 128 KB，和 iperf3 的預設相同
    "p4-size": ([("host", "rootful"), ("bridge-j", "rootful")], [t("tcp_stream", 1, 131072)], 10, 10),
    "p4-cross": ([("x-host", "rootful")], KEY + [t("tcp_stream", 1, 131072)], 10, 10),
    "p4-fwd-cross": ([("x-pasta", "rootless"), ("x-bridge", "rootless")], FWD, 5, 10),
    "p5": (LOCAL, SWEEP, 3, 10),
    # P6 改了量法（速度和 cycles 分開量），重驗 P4 的雜訊底線和 netperf 對照 iperf3
    "p4-recheck": ([("host", "rootful"), ("bridge-j", "rootful")], [t("tcp_stream", 1, 131072), t("iperf_tcp"), t("tcp_rr", 1, 1), t("sockperf", size=64, rate=50000)], 10, 10),
    "p7": (LOCAL, FORMAL, 5, 30),   # 兩次開機各跑一輪，合計 10 次
    "p7-smoke": ([("host", "rootful"), ("host", "rootless"), ("pasta", "rootless")], [t("tcp_rr", 1, 1)], 1, 3),   # 確認 service 能測量
    "p8-coarse": (CROSS, SWEEP, 3, 10),
    "p8": (CROSS, FORMAL, 5, 30),
}


def has_forwarder(s, m):
    """流量會經過 pasta 或 rootlessport 的情境。"""
    return s in ("pasta", "x-pasta") or (m == "rootless" and s.startswith("x-bridge"))


def case_id(s, m, c, rep):
    fwd = "" if c["fwd"] == "0" else f"_f{c['fwd']}"
    return f"{s}_{m}_{c['test']}_n{c['streams']}_s{c['size']}_r{c['rate']}{fwd}_rep{rep}"


def set_aside(d, kind):
    n = 1
    while (new := d.with_name(f"{d.name}.{kind}{n}")).exists():
        n += 1
    d.rename(new)
    return n


def run_case(args, s, m, c, rep):
    """回傳 ok、void 或 fail。"""
    d = ROOT / "results-raw" / args.run / "raw" / case_id(s, m, c, rep)
    cmd = ["bench/run-case.sh", "--run", args.run, "--scenario", s, "--mode", m, "--rep", str(rep),
           "--duration", str(args.duration), "--test", c["test"], "--streams", str(c["streams"]), "--rate", str(c["rate"]),
           "--fwd-cpus", c["fwd"]]
    if c["size"]:
        cmd += ["--size", str(c["size"])]
    attempt = 0
    while attempt < 5:
        if (d / "summary.json").exists():
            if json.loads((d / "summary.json").read_text())["valid"]:
                return "ok"
            set_aside(d, "void")
        elif d.exists():
            set_aside(d, "fail")
        try:
            p = subprocess.run(cmd, cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=args.duration + 180)
            out, rc = (p.stdout + p.stderr).strip(), p.returncode
        except subprocess.TimeoutExpired:
            out, rc = "逾時", 124
        if rc == 75:   # 另一個測試正在執行：等它結束，不算一次嘗試
            print("  等待另一個測試結束", flush=True)
            time.sleep(30)
            continue
        attempt += 1
        print(f"  [{attempt}] rc={rc} {out[-400:]}", flush=True)
        if rc == 0:
            return "ok"
    return "void" if rc == 3 else "fail"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--run", required=True)
    ap.add_argument("--phase", required=True, choices=PHASES)
    ap.add_argument("--reps", type=int)
    ap.add_argument("--duration", type=int)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    cells, tests, reps, duration = PHASES[args.phase]
    args.reps, args.duration = args.reps or reps, args.duration or duration

    rng = random.Random(args.run)
    todo = []
    for rep in range(1, args.reps + 1):
        batch = [(s, m, c, rep) for s, m in cells for c in tests if c["fwd"] == "0" or has_forwarder(s, m)]
        rng.shuffle(batch)
        todo += batch
    print(f"{args.phase}：{len(todo)} 次測試，每次 {args.duration} 秒", flush=True)
    if args.dry_run:
        return 0
    run_dir = ROOT / "results-raw" / args.run
    run_dir.mkdir(parents=True, exist_ok=True)
    env = subprocess.run(["python3", "-I", "host-setup/collect-env.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    (run_dir / f"env-{time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())}.json").write_text(env)

    count = {"ok": 0, "void": 0, "fail": 0}
    begin = time.time()
    for i, item in enumerate(todo, 1):
        eta = (time.time() - begin) / (i - 1) * (len(todo) - i + 1) / 60 if i > 1 else 0
        print(f"[{i}/{len(todo)}] 約剩 {eta:.0f} 分  {case_id(*item)}", flush=True)
        count[run_case(args, *item)] += 1
    subprocess.run(["python3", "-I", "bench/summarize.py", "run", str(run_dir)], cwd=ROOT, check=True)
    for d in sorted((run_dir / "raw").glob("*.fail*")) + sorted((run_dir / "raw").glob("*.void*")):
        print(f"重測過：{d.name}")   # 只留成功的結果會偏好，次數要和結果一起報告
    print(f"完成：有效 {count['ok']}、作廢 {count['void']}、失敗 {count['fail']}")
    return 0 if count["void"] + count["fail"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
