#@ host: local
#@ user: me
# 跨主機正式測量：每組 5 次、每次 30 秒
uptime -s
bench/run-suite.py --run "${RUN_ID:-manual}-p8" --phase p8 </dev/null
