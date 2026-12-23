#@ host: local
#@ user: me
# sockperf 的 client 用 1 顆和 2 顆 CPU
bench/explain.sh sockperf 5 </dev/null
# iperf3 兩種限速方式
bench/explain.sh pacing 3 </dev/null
