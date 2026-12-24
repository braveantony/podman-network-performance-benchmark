#@ host: local
#@ user: me
# host-b 重開機後，重新固定網卡中斷並檢查環境
source bench/scenarios.sh
ssh -n -o BatchMode=yes "$HOST_B" 'uptime -s; uname -r; cat /proc/sys/kernel/random/boot_id'
ssh -n -o BatchMode=yes "$HOST_B" 'cd podman-network-performance-benchmark && host-setup/40-preflight.sh'
