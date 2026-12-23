#@ host: local
#@ user: me
# 不指定 MTU 時，rootful 和 rootless 的 bridge 會拿到不同的 MTU，所以測試網路一定要明確指定。
source bench/scenarios.sh
default_mtu() { pm "$1" network create pnbtmp-default >/dev/null; pm "$1" run --rm --network pnbtmp-default "$BENCH_IMAGE" cat /sys/class/net/eth0/mtu </dev/null; pm "$1" network rm pnbtmp-default >/dev/null; }
rootful=$(default_mtu rootful); rootless=$(default_mtu rootless)
echo "預設 MTU：rootful=$rootful rootless=$rootless"
[[ $rootful != 1500 && $rootless != 1500 && $rootful != "$rootless" ]] && echo "PASS: 兩種模式的預設 MTU 不同，而且都不是 1500"
