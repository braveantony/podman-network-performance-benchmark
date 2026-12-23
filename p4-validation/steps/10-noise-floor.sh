#@ host: local
#@ user: me
# 同一個情境重複 10 次，看數字自己會飄多少；同時用 netperf 和 iperf3 互相對照
bench/run-suite.py --run "${RUN_ID:-manual}-p4-noise" --phase p4 </dev/null
