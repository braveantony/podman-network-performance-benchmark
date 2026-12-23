#@ host: local
#@ user: me
# 兩台 kernel 一致後，重測用到 host-b 的部分，並用 128 KB 訊息對照 netperf 和 iperf3
echo "host-a $(uname -r)  host-b $(source bench/scenarios.sh; ssh -n -o BatchMode=yes "$HOST_B" uname -r)"
[[ $(uname -r) == "$(source bench/scenarios.sh; ssh -n -o BatchMode=yes "$HOST_B" uname -r)" ]] && echo "PASS: 兩台 kernel 版本一致"
bench/run-suite.py --run "${RUN_ID:-manual}-p4-size" --phase p4-size </dev/null
bench/run-suite.py --run "${RUN_ID:-manual}-p4-cross" --phase p4-cross </dev/null
bench/run-suite.py --run "${RUN_ID:-manual}-p4-fwd-cross" --phase p4-fwd-cross </dev/null
