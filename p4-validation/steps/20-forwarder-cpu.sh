#@ host: local
#@ user: me
# rootless 的轉送程式（pasta、rootlessport）放在哪些 CPU 最合適：只用 CPU 0、CPU 0 和 3、不限制
bench/run-suite.py --run "${RUN_ID:-manual}-p4-fwd" --phase p4-fwd </dev/null
