#@ host: local
#@ user: me
# 跨主機粗掃：每組 3 次、每次 10 秒
uptime -s
bench/run-suite.py --run "${RUN_ID:-manual}-p8-coarse" --phase p8-coarse </dev/null
