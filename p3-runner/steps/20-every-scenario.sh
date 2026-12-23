#@ host: local
#@ user: me
# 每個支援的情境和模式都跑一次 TCP_RR
run=$(date -u +%Y%m%dT%H%M%SZ)-every-scenario
source bench/scenarios.sh >/dev/null
n=0
for s in "${SCENARIOS_LOCAL[@]}" "${SCENARIOS_CROSS[@]}"; do for m in rootful rootless; do
  if supported "$s" "$m"; then bench/run-case.sh --run "$run" --scenario "$s" --mode "$m" --test tcp_rr --duration 3 --warmup 1 </dev/null; n=$((n+1)); fi
done; done
python3 -I bench/summarize.py run "results-raw/$run" </dev/null
[[ $n -eq 17 && $(ls results-raw/"$run"/raw/*/summary.json | wc -l) -eq 17 ]] && echo "PASS: 17 個情境和模式的組合都有結果"
