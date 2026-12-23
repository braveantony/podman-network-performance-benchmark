#@ host: local
#@ user: me
# 正式測量的一輪：每組 5 次、每次 30 秒。目前是第幾次開機由 boot_id 記錄
uptime -s
cat /proc/sys/kernel/random/boot_id
bench/run-suite.py --run "${RUN_ID:-manual}-${P7_PHASE:-p7}" --phase "${P7_PHASE:-p7}" </dev/null
