#@ host: local
#@ user: me
# 另一台主機連進發布的 port 時，流量在 server container 裡走哪張網卡：eth0（經過 bridge）還是 lo
source bench/scenarios.sh >/dev/null
trap server_stop EXIT
rx() { pm "$1" exec "$SERVER" cat /sys/class/net/$2/statistics/rx_bytes </dev/null; }
declare -A LO ETH
for m in rootful rootless; do
  server_stop; server_start x-bridge $m; sleep 1
  lo0=$(rx $m lo); eth0=$(rx $m eth0)
  client_run x-bridge $m netperf -H "$(target_of x-bridge $m)" -4 -p $CTRL_PORT -t TCP_STREAM -l 3 -P 0 -- -P ,$DATA_PORT -k THROUGHPUT,TRANSPORT_MSS
  LO[$m]=$(( ($(rx $m lo) - lo0) / 1000000 )); ETH[$m]=$(( ($(rx $m eth0) - eth0) / 1000000 ))
  echo "$m server container 收到：lo=${LO[$m]} MB  eth0=${ETH[$m]} MB"
done
[[ ${ETH[rootful]} -gt 100 && ${LO[rootful]} -eq 0 ]] && echo "PASS: rootful 的流量全部從 eth0 進來，經過 bridge"
[[ ${LO[rootless]} -gt 100 && ${ETH[rootless]} -eq 0 ]] && echo "PASS: rootless 的流量全部走 lo，不經過 bridge"
server_stop; server_start macvlan rootful; sleep 1
p0=$(cat /sys/class/net/$PARENT_LOCAL/statistics/tx_bytes); e0=$(rx rootful eth0)
client_run macvlan rootful netperf -H "$(target_of macvlan rootful)" -4 -p $CTRL_PORT -t TCP_STREAM -l 2 -P 0 -- -P ,$DATA_PORT -k THROUGHPUT
p=$(( ($(cat /sys/class/net/$PARENT_LOCAL/statistics/tx_bytes) - p0) / 1000000 )); e=$(( ($(rx rootful eth0) - e0) / 1000000 ))
echo "macvlan 同一台主機：server 收到 $e MB，主機網卡送出 $p MB"
[[ $e -gt 100 && $p -lt 1 ]] && echo "PASS: 同一台主機的 macvlan 流量不經過主機網卡"
