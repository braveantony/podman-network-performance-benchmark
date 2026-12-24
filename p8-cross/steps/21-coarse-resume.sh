#@ host: local
#@ user: me
# 補跑粗掃裡因為 port 還在 TIME_WAIT 而沒跑成的 7 組，其他已完成的會跳過
bench/run-suite.py --run "${RUN_ID:-manual}-p8-coarse" --phase p8-coarse </dev/null | grep -vE '^\[[0-9]+/546\]'
