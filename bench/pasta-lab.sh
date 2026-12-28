#!/usr/bin/env bash
# P10：把單機 pasta 的路徑拆開，找出慢在哪一段、時間花在哪裡。
#   bench/pasta-lab.sh <路徑> [iperf3 client 的額外參數...]
# 路徑（client -> server）：
#   full    client container(pasta) -> server container(pasta -p)
#   client  client container(pasta) -> 主機上的 server，只經過 client 端的 pasta
#   server  主機上的 client -> 主機的實體位址 -> server container(pasta -p)，只經過 server 端的 pasta（tap，和 full 相同）
#   splice  同上，但連 127.0.0.1，pasta 會改用 splice 捷徑，和 full 不同
#   none    兩邊都用主機網路，不經過 pasta
# 環境變數：
#   REPS=3 SEC=10     次數和每次秒數
#   PIN=1             pasta 固定在 CPU 0（和 P7 相同）；0 為不限制
#   PASTA_DIR=<目錄>  client 端改用這個目錄裡的 pasta（系統安裝的不動）
#   PASTA_OPTS=<選項>  client 端 pasta 的額外選項，例如 --mtu,1500
#   TARGET=<位址>     client 改連這個位址
#   SLOW_SERVER=1     在 server 的 CPU 上多跑一個空轉程式，讓 server 收得比較慢
#   TCP_WMEM="a b c"  暫時改主機的 tcp_wmem，結束時還原
#   TRACE=<檔案>      用 bpftrace 記錄 client 連線的時間軸
set -Eeuo pipefail
if [[ -z ${PNB_LOCKED:-} ]]; then exec env PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@"; fi
cd "$(dirname "$0")/.."
source bench/scenarios.sh
path=$1; shift
: "${REPS:=3}" "${SEC:=10}" "${PIN:=1}"
case "${path}" in
  full) cn=pasta sn=pasta ;; client) cn=pasta sn=host ;;
  server | splice) cn=host sn=pasta ;; none) cn=host sn=host ;; *) echo "不認得的路徑 ${path}" >&2; exit 2 ;;
esac
tmp="$(mktemp -d)"; old_wmem="$(sysctl -n net.ipv4.tcp_wmem)"
cleanup() {
  [[ "$(sysctl -n net.ipv4.tcp_wmem)" == "${old_wmem}" ]] || sudo sysctl -q -w net.ipv4.tcp_wmem="${old_wmem}"
  sudo podman rm -f -t 0 pnb-observer >/dev/null 2>&1 || true
  if [[ -n ${slow:-} ]]; then kill "${slow}" 2>/dev/null || true; fi
  client_stop pasta; server_stop; rm -rf "${tmp}"
}
trap cleanup EXIT
client_stop pasta; server_stop
if [[ -n ${PASTA_OPTS:-} ]]; then eval "$(declare -f network_of | sed '1s/network_of/network_orig/')"; fi
SERVER_CPU=1 server_start "${sn}" rootless iperf3
if [[ -n ${PASTA_OPTS:-} ]]; then network_of() { if [[ $1 == pasta ]]; then echo "pasta:${PASTA_OPTS}"; else network_orig "$1"; fi; }; fi
if [[ -n ${PASTA_DIR:-} ]]; then
  printf '[engine]\nhelper_binaries_dir=["%s","/usr/local/libexec/podman","/usr/local/lib/podman","/usr/libexec/podman","/usr/lib/podman","/usr/local/bin","/usr/bin"]\n' "${PASTA_DIR}" >"${tmp}/c.conf"
  CONTAINERS_CONF_OVERRIDE="${tmp}/c.conf" client_start "${cn}" rootless
else client_start "${cn}" rootless; fi
pids="$(pgrep -u "$(id -u)" '^(pasta|passt)' || true)"
if [[ ${PIN} == 1 ]]; then for p in ${pids}; do taskset -acp 0 "${p}" >/dev/null; done; fi
[[ -z ${TCP_WMEM:-} ]] || sudo sysctl -q -w net.ipv4.tcp_wmem="${TCP_WMEM}"
case "${path}" in
  full | client) target="$(target_of pasta rootless)" ;; server) target="$(target_of x-pasta rootless)" ;; *) target=127.0.0.1 ;;
esac
target="${TARGET:-${target}}"
if [[ ${SLOW_SERVER:-0} == 1 ]]; then taskset -c 1 timeout $((REPS * (SEC + 3) + 10)) sh -c 'while :; do :; done' & slow=$!; fi
sleep 1
ticks() { local t=0 p; for p in ${pids}; do t=$((t + $(awk '{print $14+$15}' "/proc/${p}/stat"))); done; echo "${t}"; }
echo "== ${path} pin=${PIN} pasta=$(for p in ${pids}; do readlink "/proc/${p}/exe"; done | sort | uniq -c | tr -s ' \n' ' ') wmem=$(sysctl -n net.ipv4.tcp_wmem | tr '\t' ' ') 參數：${*:-無}${PASTA_OPTS:+ pasta 選項：${PASTA_OPTS}}${TARGET:+ 連到：${TARGET}}${SLOW_SERVER:+ server 變慢}"
if [[ -n ${TRACE:-} ]]; then
  sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus 3 \
    -v /sys/kernel/debug:/sys/kernel/debug -v "${PWD}/bench:/b:ro" "localhost/pnb-observer:${BENCH_IMAGE_VERSION}-$(uname -r)" \
    timeout -s INT $((SEC + 4)) bpftrace -B line /b/pasta-timeline.bt </dev/null >"${TRACE}" 2>&1 & obs=$!
  for _ in $(seq 100); do grep -q Attaching "${TRACE}" && break; sleep 0.1; done; sleep 1; REPS=1
fi
for r in $(seq "${REPS}"); do
  c0=$(ticks)
  client_exec "${cn}" rootless taskset -c 2 iperf3 -c "${target}" -4 -t "${SEC}" -J "$@" >"${tmp}/o" || { cat "${tmp}/o"; exit 1; }
  c1=$(ticks)
  python3 -I - "${tmp}/o" "${r}" "$((c1 - c0))" "${SEC}" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); e=d["end"]
iv=[round(i["sum"]["bits_per_second"]/1e9,2) for i in d["intervals"]]
print("第 %s 次 %6.2f Gbit/s 重傳 %5d pasta CPU %3d%%  每秒：%s"%(sys.argv[2],e["sum_received"]["bits_per_second"]/1e9,e["sum_sent"].get("retransmits",0),int(sys.argv[3])/float(sys.argv[4]),iv))
PY
done
if [[ -n ${TRACE:-} ]]; then wait "${obs}" || true; fi
