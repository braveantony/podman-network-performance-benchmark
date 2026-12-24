#!/usr/bin/env python3
"""正式測量的統計：每組和基準比較，產出 comparisons.csv 和 medians.json。

一次開機是一個獨立單位，重複測量不是。所以兩次開機分開檢定，再看是否一致：
- 單機（P7，兩次開機各 5 次）：兩次方向相同、兩次的範圍都不重疊、兩次的差距都大於雜訊底線，才寫「有差異」。
- 跨主機（P8，一次開機 5 次）：最多寫「這次開機有差異」。
p 值是 Mann-Whitney U（單機用按開機分層的 van Elteren 合併）再做 Holm 校正，只當輔助。
信賴區間是在每次開機內重抽樣，只反映同一次開機內的變動，不含換一次開機的變動。
"""
import csv, json, math, statistics as st, sys
from itertools import combinations
from pathlib import Path
import numpy as np
from scipy import stats

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "analysis" / "out"
P7 = ["20261223T193239Z-p7", "20261224T011043Z-p7"]
P8 = ["20261224T105009Z-p8"]
# (測項, 大小, 指標, 越高越好, 雜訊底線 %)；底線來自 P4 同一情境自己比自己
METRICS = [
    ("tcp_stream", "131072", "gbps", True, 4), ("tcp_stream", "16384", "gbps", True, 4),
    ("tcp_stream", "1024", "gbps", True, 4), ("tcp_rr", "1", "tps", True, 1.3),
    ("tcp_crr", "1", "tps", True, 1.3), ("sockperf", "64", "p50_us", False, 5),
    ("sockperf", "64", "p99_us", False, 5), ("iperf_tcp", "0", "cycles_per_byte", False, 4),
    ("rrul", "0", "gbps", True, 4), ("rrul", "0", "p50_us", False, 5),
]
B = 10000
rng = np.random.default_rng(20261224)


def load(run):
    rows = [r for r in csv.DictReader(open(ROOT / "results" / run / "summary.csv")) if r["valid"] == "True"]
    cells = {}
    for r in rows:
        for t, size, m, *_ in METRICS:
            if r["test"] == t and r["size"] == size and r[m]:
                cells.setdefault((r["scenario"], r["mode"], r["fwd_cpus"], t, size, m), []).append(float(r[m]))
    return cells


def boot_ratio(pairs):
    """各次開機的中位數比例取幾何平均；重抽樣只在開機內進行。"""
    point = math.exp(st.mean(math.log(st.median(a) / st.median(b)) for a, b in pairs))
    logs = np.zeros(B)
    for a, b in pairs:
        a, b = np.array(a), np.array(b)
        ma = np.median(a[rng.integers(0, len(a), (B, len(a)))], axis=1)
        mb = np.median(b[rng.integers(0, len(b), (B, len(b)))], axis=1)
        logs += np.log(ma / mb) / len(pairs)
    lo, hi = np.exp(np.percentile(logs, [2.5, 97.5]))
    return point, lo, hi


def cliff(a, b):
    return sum((x > y) - (x < y) for x in a for y in b) / (len(a) * len(b))


def pvalue(pairs):
    if len(pairs) == 1:
        a, b = pairs[0]
        return stats.mannwhitneyu(a, b, alternative="two-sided", method="exact" if len(set(a + b)) == len(a + b) else "asymptotic").pvalue
    # 分層排列檢定：列舉每次開機內所有分組方式，統計量是各層 U 的總和
    dists, obs, mean = [], 0.0, 0.0
    for a, b in pairs:
        ranks = stats.rankdata(a + b); n = len(a)
        dists.append([sum(ranks[list(c)]) for c in combinations(range(len(ranks)), n)])
        obs += sum(ranks[:n]); mean += n * (len(ranks) + 1) / 2
    x, y = np.array(dists[0]), np.array(dists[1])
    allsum = (x[:, None] + y[None, :]).ravel()
    return float(np.mean(np.abs(allsum - mean) >= abs(obs - mean) - 1e-9))


def compare(group, runs, target, base, label):
    out = []
    for t, size, m, higher, floor in METRICS:
        pairs = []
        for cells in runs:
            a, b = cells.get((*target, t, size, m)), cells.get((*base, t, size, m))
            if not a or not b:
                break
            pairs.append((a, b))
        if len(pairs) != len(runs):
            continue
        ratio, lo, hi = boot_ratio(pairs)
        per = [st.median(a) / st.median(b) for a, b in pairs]
        ds = [cliff(a, b) for a, b in pairs]
        same = len({r > 1 for r in per}) == 1
        ok = same and all(abs(d) == 1 for d in ds) and all(abs(r - 1) * 100 > floor for r in per)
        verdict = "不能下結論"
        if ok:
            better = (ratio > 1) == higher
            verdict = ("較好" if better else "較差") + ("" if len(runs) > 1 else "（只有一次開機）")
        out.append({"group": group, "kind": label, "target": "/".join(target), "base": "/".join(base), "test": t, "size": size,
                    "metric": m, "diff_pct": round((ratio - 1) * 100, 2), "ci_lo_pct": round((lo - 1) * 100, 2), "ci_hi_pct": round((hi - 1) * 100, 2),
                    "per_boot_pct": " ".join(f"{(r - 1) * 100:.2f}" for r in per), "cliff": " ".join(f"{d:.2f}" for d in ds),
                    "p": pvalue(pairs), "noise_floor_pct": floor, "verdict": verdict})
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    local, cross = [load(r) for r in P7], [load(r) for r in P8]
    rows = []
    for group, runs, pre in (("單機", local, ""), ("跨主機", cross, "x-")):
        cfgs = sorted({k[:3] for k in runs[0]})
        base = (pre + "host", "rootful", "0")
        for c in cfgs:
            if c != base:
                rows += compare(group, runs, c, base, "和 rootful host 比")
        for s in ("host", "bridge", "bridge-j"):
            if (pre + s, "rootless", "0") in cfgs:
                rows += compare(group, runs, (pre + s, "rootless", "0"), (pre + s, "rootful", "0"), "rootless 和 rootful 比")
        for s in ("bridge", "pasta"):
            if (pre + s, "rootless", "0-3") in cfgs:
                rows += compare(group, runs, (pre + s, "rootless", "0-3"), (pre + s, "rootless", "0"), "轉送程式不限 CPU 和固定比")
    # Holm：每個 group 和 kind 是一組假設
    for key in {(r["group"], r["kind"]) for r in rows}:
        fam = sorted((r for r in rows if (r["group"], r["kind"]) == key), key=lambda r: r["p"])
        run = 0.0
        for i, r in enumerate(fam):
            run = max(run, min(1.0, r["p"] * (len(fam) - i)))
            r["p_holm"] = run
    for r in rows:
        r["p"], r["p_holm"] = f"{r['p']:.2g}", f"{r['p_holm']:.2g}"
    with open(OUT / "comparisons.csv", "w", newline="") as f:
        w = csv.DictWriter(f, rows[0].keys()); w.writeheader(); w.writerows(rows)
    med = [{"group": g, "scenario": k[0], "mode": k[1], "fwd": k[2], "test": k[3], "size": k[4], "metric": k[5],
            "median": round(st.mean(st.median(c[k]) for c in runs), 4), "per_boot": [round(st.median(c[k]), 4) for c in runs],
            "min": min(min(c[k]) for c in runs), "max": max(max(c[k]) for c in runs)}
           for g, runs in (("單機", local), ("跨主機", cross)) for k in sorted(runs[0])]
    json.dump(med, open(OUT / "medians.json", "w"), ensure_ascii=False, indent=0)
    for r in rows:
        print(r["group"], r["kind"], r["target"], r["test"], r["size"], r["metric"], f"{r['diff_pct']}% [{r['ci_lo_pct']}, {r['ci_hi_pct']}]",
              "各次", r["per_boot_pct"], "p_holm", r["p_holm"], r["verdict"], sep=" | ")


main()
