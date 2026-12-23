#!/usr/bin/env python3
"""把一組測試的原始輸出整理成 summary.json，或把整個 run 合併成 summary.csv。

  summarize.py case <case 目錄>     寫 summary.json；品質不合格時結束碼為 3
  summarize.py run  <run 目錄>      合併 raw/*/summary.json，寫 summary.csv
"""
import csv
import json
import pathlib
import re
import statistics
import sys

STEAL_LIMIT = 2.0   # 平均 %steal 超過就作廢重測（PLAN 第 5 節）
MIN_CYCLES = 400e6   # 有明顯流量但每秒 cycles 接近閒置，代表觀察時間和測試沒有對上。不看 CPU%：小流量時同樣的負載會量到 0–56%（P4）
OBSERVER_CPU = "3"


def parse_netperf(text, case):
    groups = [dict(re.findall(r"^(\w+)=(.*)$", g, re.M)) for g in re.split(r"^INSTANCE=\d+$", text, flags=re.M)[1:]]
    if len(groups) != case["streams"]:
        raise ValueError(f"只有 {len(groups)}/{case['streams']} 個 netperf 結果")
    total = sum(float(g["THROUGHPUT"]) for g in groups)
    r = {"mss": int(groups[0]["TRANSPORT_MSS"]), "retrans": sum(int(g["LOCAL_TRANSPORT_RETRANS"]) for g in groups)}
    if case["test"] == "tcp_stream":
        r["gbps"] = total / 1000
    else:
        r["tps"] = total
        # 多條連線時取各連線百分位數的中位數；原始值留在 client.out
        for k in ("P50", "P90", "P99"):
            r[f"{k.lower()}_us"] = statistics.median(float(g[f"{k}_LATENCY"]) for g in groups)
    return r


def parse_iperf(text, case):
    end = json.loads(text)["end"]
    if case["test"] == "iperf_udp":
        recv = end.get("sum_received") or end["sum"]
        s = end["sum"]
        return {"gbps": recv["bits_per_second"] / 1e9, "sent_gbps": end["sum_sent"]["bits_per_second"] / 1e9,
                "loss_pct": s["lost_percent"], "jitter_us": s["jitter_ms"] * 1000}
    return {"gbps": end["sum_received"]["bits_per_second"] / 1e9, "retrans": end["sum_sent"].get("retransmits")}


def parse_sockperf(text, case):
    pct = {k: float(v) for k, v in re.findall(r"percentile (\d+\.\d+) =\s+([\d.]+)", text)}
    valid = re.search(r"\[Valid Duration\] RunTime=([\d.]+) sec; SentMessages=(\d+); ReceivedMessages=(\d+)", text)
    dropped = re.search(r"# dropped messages = (\d+)", text)
    return {"p50_us": pct["50.000"], "p90_us": pct["90.000"], "p99_us": pct["99.000"], "p999_us": pct["99.900"],
            "tps": int(valid[2]) / float(valid[1]), "samples": int(valid[3]), "dropped": int(dropped[1])}


def parse_flent(text, case):
    """Flent 前後各有 5 秒只量延遲，中間 duration 秒加壓；加壓前和加壓中的延遲分開算。"""
    doc = json.loads(text)
    res, x = doc["results"], doc["x_values"]
    start, end = 5, 5 + case["duration"]

    def values(name, lo, hi):
        return [v for t, v in zip(x, res[name]) if v is not None and lo <= t < hi]
    down, up = values("TCP download sum", start, end), values("TCP upload sum", start, end)
    udp = [k for k in res if k.startswith("Ping (ms) UDP")]
    runners = {doc["metadata"]["SERIES_META"][k].get("RUNNER") for k in udp}
    if runners != {"IrttRunner"}:
        raise ValueError(f"UDP 延遲不是用 irtt 量的：{runners}")
    idle = [v for k in udp for v in values(k, 0, start - 0.5)]
    load = [v for k in udp for v in values(k, start + 0.5, end)]
    if not (down and up and idle and load):
        raise ValueError(f"Flent 結果不完整：down={len(down)} up={len(up)} idle={len(idle)} load={len(load)}")
    d, u = statistics.mean(down) / 1000, statistics.mean(up) / 1000
    q = statistics.quantiles(load, n=100, method="inclusive")
    return {"gbps": d + u, "down_gbps": d, "up_gbps": u, "idle_p50_us": statistics.median(idle) * 1000,
            "p50_us": q[49] * 1000, "p99_us": q[98] * 1000, "samples": len(load)}


def window(case):
    """要計算的取樣範圍（每秒一筆）。去掉頭尾：開始有啟動雜訊，結束可能不滿 1 秒。
    rrul 前後各 5 秒、sockperf 前 2 秒沒有加壓，也要去掉。"""
    head, tail = {"rrul": (6, 6), "sockperf": (3, 1)}.get(case["test"], (1, 1))
    return slice(head, -tail)


def cpu_from_mpstat(path, win):
    """每顆 CPU 在加壓期間的平均使用率。"""
    stats = json.loads(path.read_text())["sysstat"]["hosts"][0]["statistics"]
    if len(stats) > 1:   # sockperf 只有一筆，涵蓋整段時間
        stats = stats[win]
    busy, steal, soft = {}, [], []
    for s in stats:
        for c in s["cpu-load"]:
            if c["cpu"] in ("all", "-1"):
                steal.append(c["steal"])
                soft.append(c["soft"])
            else:
                busy.setdefault(c["cpu"], []).append(100 - c["idle"] - c["iowait"] - c["steal"])
    return {k: statistics.mean(v) for k, v in busy.items()}, statistics.mean(steal), statistics.mean(soft)


def perf_rates(path, win):
    """回傳 {(CPU, 事件): 每秒平均}。舊格式沒有分 CPU，CPU 記為 all。"""
    per = {}
    for line in path.read_text().splitlines():
        f = [x.strip() for x in line.split(",")]
        cpu = "all"
        if len(f) > 4 and f[1].startswith("CPU"):
            cpu = f.pop(1)[3:]
        if len(f) > 3 and f[1].isdigit():
            per.setdefault((cpu, f[3]), []).append(float(f[1]))
    return {k: statistics.mean(v[win]) for k, v in per.items()}


def tcp_counter(path, name):
    lines = path.read_text().splitlines()
    for head, vals in zip(lines, lines[1:]):
        if head.startswith("Tcp:") and "RetransSegs" in head:
            return int(vals.split()[head.split().index(name)])
    return None


def summarize_case(d):
    case = json.loads((d / "case.json").read_text())
    text = (d / "client.out").read_text()
    test = case["test"]
    parser = parse_iperf if test.startswith("iperf") else {"sockperf": parse_sockperf, "rrul": parse_flent}.get(test, parse_netperf)
    r = parser(text, case)

    busy, steal, soft = cpu_from_mpstat(d / "mpstat.json", window(case))
    r["cpu_pct"] = sum(v for k, v in busy.items() if k != OBSERVER_CPU)   # 100 = 用滿一顆 CPU
    r |= {f"cpu{k}_pct": v for k, v in sorted(busy.items())}
    r["softirq_pct"], r["steal_pct"] = soft, steal
    # P6 起 cycles 在第二次負載（cost.out）量，要除以那一次的流量；更早的資料只有一次負載
    if (d / "cost.out").exists():
        cost_case = {**case, "duration": case["cost_duration"]}
        cost = parser((d / "cost.out").read_text(), cost_case)
    else:
        cost_case, cost = case, r
    perf = perf_rates(d / "perf-stat.csv", window(cost_case))
    total = {e: sum(v for (_, ev), v in perf.items() if ev == e) for e in ("cycles", "instructions")}
    r["cycles_per_s"], r["instructions_per_s"] = total["cycles"], total["instructions"]
    r |= {f"cpu{c}_cycles_per_s": v for (c, e), v in sorted(perf.items()) if e == "cycles" and c != "all"}
    if r.get("gbps"):
        r["cpu_pct_per_gbps"] = r["cpu_pct"] / r["gbps"]
    if cost.get("gbps"):
        r["cost_gbps"] = cost["gbps"]
        r["cycles_per_byte"] = total["cycles"] / (cost["gbps"] * 1e9 / 8)
    if case["test"].startswith("iperf") and case["rate"]:   # 限速測試：沒達標的不能拿來比較固定流量的成本
        r["rate_achieved"] = r["gbps"] / case["rate"]
        r["cost_rate_achieved"] = cost["gbps"] / case["rate"]
    if cost.get("tps"):
        r["cost_tps"] = cost["tps"]
        r["cycles_per_txn"] = total["cycles"] / cost["tps"]
    for side in ("server", "client"):
        r[f"{side}_retrans_segs"] = tcp_counter(d / f"{side}-net.after", "RetransSegs") - tcp_counter(d / f"{side}-net.before", "RetransSegs")
    problems = []
    if steal > STEAL_LIMIT:
        problems.append(f"%steal {steal:.1f} 超過 {STEAL_LIMIT}")
    busy_load = (r.get("gbps") or 0) >= 1 or (r.get("tps") or 0) >= 5000   # 流量很小時 CPU 低是正常的，例如 pasta
    if busy_load and total["cycles"] < MIN_CYCLES:
        problems.append(f"加壓期間每秒只有 {total['cycles'] / 1e6:.0f}M cycles，觀察時間可能沒有對上")
    if (d / "client-host-mpstat.json").exists():
        b, s, _ = cpu_from_mpstat(d / "client-host-mpstat.json", window(case))
        r["client_host_cpu_pct"], r["client_host_steal_pct"] = sum(b.values()), s
        if s > STEAL_LIMIT:
            problems.append(f"client 主機 %steal {s:.1f} 超過 {STEAL_LIMIT}")
    r = {k: round(v, 4) if isinstance(v, float) else v for k, v in r.items()}
    out = {**case, "valid": not problems, "problems": problems, **r}
    (d / "summary.json").write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n")
    show = [f"{k}={r[k]:.2f}" for k in ("gbps", "tps", "idle_p50_us", "p50_us", "p99_us", "loss_pct", "cpu_pct", "steal_pct") if r.get(k) is not None]
    print(("有效  " if out["valid"] else "作廢  ") + case["id"], *show, *problems)
    return 0 if out["valid"] else 3


def summarize_run(d):
    rows = [json.loads(p.read_text()) for p in sorted(d.glob("raw/*/summary.json"))]
    keys = list(dict.fromkeys(k for r in rows for k in r))
    with open(d / "summary.csv", "w", newline="") as f:
        w = csv.DictWriter(f, keys)
        w.writeheader()
        w.writerows({**r, "problems": "; ".join(r["problems"])} for r in rows)
    print(f"已合併 {len(rows)} 筆：{d.name}/summary.csv")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("case", "run"):
        sys.exit(__doc__)
    sys.exit({"case": summarize_case, "run": summarize_run}[sys.argv[1]](pathlib.Path(sys.argv[2])))
