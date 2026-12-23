#@ host: local
#@ user: me
# 單機所有情境、所有測項，每組 3 次、每次 10 秒
bench/run-suite.py --run "${RUN_ID:-manual}-p5" --phase p5 </dev/null
