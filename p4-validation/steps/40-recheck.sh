#@ host: local
#@ user: me
# P6 改了量法（速度和 cycles 分開量），重驗雜訊底線和 netperf 對照 iperf3
bench/run-suite.py --run "${RUN_ID:-manual}-p4-recheck" --phase p4-recheck </dev/null
