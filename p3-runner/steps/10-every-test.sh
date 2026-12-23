#@ host: local
#@ user: me
# 每個測項在同一個情境各跑一次，確認都能產生完整結果
run=$(date -u +%Y%m%dT%H%M%SZ)-every-test
one() { bench/run-case.sh --run "$run" --scenario bridge-j --mode rootless --duration 3 --warmup 1 "$@" </dev/null; }
one --test tcp_stream --streams 4 --size 65536
one --test tcp_rr --streams 4 --size 1024
one --test tcp_crr
one --test udp_rr
one --test iperf_tcp --rate 1
one --test iperf_udp --rate 1
one --test sockperf --rate 10000
one --test rrul
python3 -I bench/summarize.py run "results-raw/$run" </dev/null
[[ $(python3 -I -c 'import csv,sys; print(sum(r["valid"]=="True" for r in csv.DictReader(open(sys.argv[1]))))' "results-raw/$run/summary.csv") -eq 8 ]] && echo "PASS: 8 個測項都有有效結果"
cpu=$(python3 -I -c 'import csv,sys; print(*[r["cpu_pct"] for r in csv.DictReader(open(sys.argv[1])) if r["test"]=="sockperf"])' "results-raw/$run/summary.csv" </dev/null)
echo "sockperf 加壓期間 CPU=$cpu%"
awk -v c="$cpu" 'BEGIN {exit !(c > 20)}' && echo "PASS: sockperf 的 CPU 取樣和測試時間對得上"
