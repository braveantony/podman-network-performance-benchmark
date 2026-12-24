#!/usr/bin/env python3
"""把 medians.json 整理成網站圖表用的資料。只取轉送程式固定在 CPU 0 的那一組。"""
import json
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
ORDER = ["host", "macvlan", "ipvlan", "bridge", "bridge-j", "pasta"]
LABEL = {"bridge": "bridge（MTU 1500）", "bridge-j": "bridge（MTU 9000）"}
out = {}
for r in json.load(open(ROOT / "analysis/out/medians.json")):
    if r["fwd"] != "0":
        continue
    s = r["scenario"].removeprefix("x-")
    size = f"_{r['size']}" if r["test"] == "tcp_stream" else ""
    key = f"{'local' if r['group'] == '單機' else 'cross'}.{r['test']}{size}.{r['metric']}"
    out.setdefault(key, []).append({"name": LABEL.get(s, s), "mode": r["mode"], "value": r["median"], "min": r["min"], "max": r["max"],
                                    "o": (ORDER.index(s), r["mode"])})
for rows in out.values():
    rows.sort(key=lambda x: x["o"])
for rows in out.values():
    for x in rows:
        del x["o"]
(ROOT / "website/src/data/results.json").write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")
