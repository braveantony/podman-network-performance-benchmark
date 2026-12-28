#!/usr/bin/env bash
# P10：檢查修改過的 pasta 有沒有副作用。client container 用指定的 pasta。
#   bench/pasta-risk.sh stall  <pasta 目錄>   server 先 8 秒不收資料，量 pasta 的 CPU；之後收完並核對內容
#   bench/pasta-risk.sh remote <pasta 目錄>   連到另一台主機，量頻寬、來回次數（iperf3、netperf）
#     目錄寫 host 時 client 直接用主機網路，當作對照。PARTIAL=1 另外數 pasta 送不完的次數
set -Eeuo pipefail
if [[ -z ${PNB_LOCKED:-} ]]; then exec env PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@"; fi
cd "$(dirname "$0")/.."; source bench/scenarios.sh
what=$1 dir=$2; tmp="$(mktemp -d)"
rb() { ssh -n -o BatchMode=yes "${HOST_B}" "$@"; }
cleanup() {
  podman rm -f -t 0 "${CLIENT}" >/dev/null 2>&1 || true
  [[ -z ${srv:-} ]] || kill "${srv}" 2>/dev/null || true
  [[ ${what} != remote ]] || rb "sudo podman rm -f -t 0 pnb-risk" >/dev/null 2>&1 || true
  rm -rf "${tmp}"
}
trap cleanup EXIT
printf '[engine]\nhelper_binaries_dir=["%s","/usr/local/libexec/podman","/usr/local/lib/podman","/usr/libexec/podman","/usr/lib/podman","/usr/local/bin","/usr/bin"]\n' "${dir}" >"${tmp}/c.conf"
head -c 1G /dev/urandom >"${tmp}/data"
net=pasta; [[ ${dir} != host ]] || net=host
CONTAINERS_CONF_OVERRIDE="${tmp}/c.conf" podman run -d --name "${CLIENT}" --network "${net}" -v "${tmp}/data:/data:ro" "${BENCH_IMAGE}" sleep infinity >/dev/null
pid="$(pgrep -u "$(id -u)" '^passt' || true)"
echo "== ${what} $(basename "${dir}")"
[[ ${net} == host || $(readlink "/proc/${pid}/exe") == "$(realpath "${dir}")"/* ]]
ticks() { [[ -n ${pid} ]] || { echo 0; return; }; awk '{print $14+$15}' "/proc/${pid}/stat"; }
case "${what}" in
  stall)
    python3 -I - >"${tmp}/srv" <<'PY' & srv=$!
import hashlib, socket, time
s = socket.create_server(("0.0.0.0", 5201)); c, _ = s.accept()
time.sleep(8); t = time.time(); h = hashlib.sha256(); n = 0
while b := c.recv(1 << 20):
    h.update(b); n += len(b)
print(h.hexdigest(), n, f"{n*8/1e9/(time.time()-t):.2f} Gbit/s")
PY
    sleep 1
    podman exec "${CLIENT}" bash -c 'cat /data >/dev/tcp/169.254.1.2/5201' & cl=$!
    sleep 2; a=$(ticks); sleep 5; b=$(ticks)
    echo "server 不收資料時，pasta 的 CPU：$(awk "BEGIN{printf \"%.1f\", ($b-$a)/5}")%"
    wait "${cl}"; wait "${srv}"; srv=
    read -r got n rate _ <"${tmp}/srv"
    echo "收到 ${n} bytes，恢復後 ${rate} Gbit/s"
    [[ ${got} == "$(sha256sum <"${tmp}/data" | cut -d' ' -f1)" ]] && echo "PASS: 內容相同" ;;
  remote)
    ip="$(rb "ip -j -4 route get 1.1.1.1" | python3 -I -c 'import json,sys;print(json.load(sys.stdin)[0]["prefsrc"])')"
    rb "sudo podman run -d --name pnb-risk --network host ${BENCH_IMAGE} bash -c 'iperf3 -s -4 >/dev/null & exec netserver -D -4 -p ${CTRL_PORT}'" >/dev/null; sleep 2
    if [[ -n ${PARTIAL:-} ]]; then
      sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus 3 -v /sys/kernel/debug:/sys/kernel/debug \
        "localhost/pnb-observer:${BENCH_IMAGE_VERSION}-$(uname -r)" timeout -s INT 25 bpftrace -e '
        kprobe:tcp_sendmsg /comm=="passt.avx2"/ { @w[tid]=arg2; }
        kretprobe:tcp_sendmsg /@w[tid]/ { if ((int32)retval < (int32)@w[tid]) { @partial=count(); } else { @complete=count(); } delete(@w[tid]); }
        tracepoint:tcp:tcp_retransmit_skb /args->dport==5201/ { @retransmit[args->sport]=count(); }
        END { clear(@w); }' </dev/null >"${tmp}/bpf" 2>&1 & bpf=$!; sleep 4
    fi
    for i in $(seq "${REPS:-3}"); do
      a=$(ticks)
      podman exec "${CLIENT}" iperf3 -c "${ip}" -4 -t 3 -J >"${tmp}/o"
      b=$(ticks)
      rr=$(podman exec "${CLIENT}" netperf -P0 -H "${ip}" -p "${CTRL_PORT}" -t TCP_RR -l 2 | awk 'NF>=6{print $6; exit}')
      python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["end"];print("%.2f Gbit/s，重傳 %d，pasta CPU %d%%，TCP_RR 每秒 %s"%(e["sum_received"]["bits_per_second"]/1e9,e["sum_sent"]["retransmits"],int(sys.argv[2])/3,sys.argv[3]))' "${tmp}/o" $((b - a)) "${rr}"
    done
    if [[ -n ${bpf:-} ]]; then wait "${bpf}" || true; grep '^@' "${tmp}/bpf" | sed -E 's/@retransmit\[.*\]/@retransmit/'; fi ;;
esac
