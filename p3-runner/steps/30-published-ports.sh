#@ host: local
#@ user: me
# 經過 port 轉發的情境最容易出問題：每種工具都要能連到 server
run=$(date -u +%Y%m%dT%H%M%SZ)-published
n=0
for c in "pasta rootless" "x-pasta rootless" "x-bridge-j rootful" "x-bridge-j rootless"; do for t in tcp_stream iperf_udp sockperf rrul; do
  set -- $c
  if [[ $t == tcp_stream ]]; then k="--streams 4"; elif [[ $t == iperf_udp ]]; then k="--rate 0.2"; else k=""; fi
  bench/run-case.sh --run "$run" --scenario "$1" --mode "$2" --test "$t" $k --duration 3 --warmup 1 </dev/null; n=$((n+1))
done; done
python3 -I bench/summarize.py run "results-raw/$run" </dev/null
[[ $n -eq 16 && $(ls results-raw/"$run"/raw/*/summary.json | wc -l) -eq 16 ]] && echo "PASS: 經過 port 轉發的情境，4 種工具都有結果"
