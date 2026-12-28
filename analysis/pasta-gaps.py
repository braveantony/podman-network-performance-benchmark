#!/usr/bin/env python3
"""P10：從 pasta-timeline.bt 的紀錄算出傳輸期間停頓多久、當時的狀態。

停頓 = client 端的 pasta 超過 20 ms 沒有送出資料。每次停頓列出：
  - 停頓前這一段有沒有「送不完」（want > ret），也就是有資料被丟掉
  - 叫醒傳輸的計時器，以及當時 client 以為的額度、pasta 那端實際的額度
用法：pasta-gaps.py <紀錄檔>
"""
import re
import sys
from collections import Counter

send, timer = [], []
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.split()
    if len(f) < 3 or not f[0].isdigit():
        continue
    kv = {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)", line)}
    if f[1] == "SEND":
        send.append((int(f[0]), kv["want"], kv["ret"]))
    elif f[1] == "TIMER":
        timer.append((int(f[0]), f[2], kv))
big = [t for t, w, _ in send if w > 1000]
send = [s for s in send if big[0] <= s[0] <= big[-1]]
total = send[-1][0] - send[0][0]
wait, count, cut, prev = Counter(), Counter(), 0, ""
print("  時間ms 停頓ms 先前送不完 計時器  client以為的額度 / MSS  實際額度  實際未確認")
for (a, w, r), (b, _, _) in zip(send, send[1:]):
    cut += r < w
    if b - a <= 20000:
        continue
    hit = [(n, k) for t, n, k in timer if a < t <= b]
    if hit:
        n, k = hit[0]
        small = k["client_wnd"] < k["mss"] and k["client_out"] == 0
        kind = "資料被丟掉" if cut else "丟掉後的再次逾時" if "丟掉" in prev and "retransmit" in n else "額度太小且沒通知" if small else "其他"
        print(f"  {(a-send[0][0])/1e3:6.0f} {(b-a)/1e3:6.0f} {cut:6d}      {'PROBE0' if 'probe0' in n else 'RTO':6s}  {k['client_wnd']:9d} / {k['mss']}  {k['real_wnd']:9d}  {k['real_unacked']:9d}")
    else:
        kind = "其他"
        print(f"  {(a-send[0][0])/1e3:6.0f} {(b-a)/1e3:6.0f} {cut:6d}      沒有計時器")
    wait[kind] += b - a
    count[kind] += 1
    cut, prev = 0, kind
print(f"傳輸 {total/1e6:.2f} 秒，停頓 {sum(count.values())} 次，共 {sum(wait.values())/1e6:.2f} 秒，佔 {100*sum(wait.values())/total:.0f}%")
for k in wait:
    print(f"  {k}：{count[k]} 次，{wait[k]/1e6:.2f} 秒")
