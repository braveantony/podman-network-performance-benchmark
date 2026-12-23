#!/usr/bin/env bash
# P6：單機 pasta 不限速時，追蹤 pasta 送往 server 的 socket、client 的重傳和網卡丟棄。
#   bench/trace-pasta.sh <說明> [iperf3 client 的額外參數...]
# 設定 TCP_WMEM="<min> <default> <max>" 時，暫時改主機的 net.ipv4.tcp_wmem，結束時還原。
# 只看原因，不當作正式的效能數字：bpftrace 本身有開銷。
set -Eeuo pipefail
if [[ -z ${PNB_LOCKED:-} ]]; then exec env PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@"; fi
cd "$(dirname "$0")/.."
SERVER_CPU=1; CLIENT_CPU=2; OBSERVER_CPU=3
source bench/scenarios.sh
label=$1; shift
sec=10
old_wmem="$(sysctl -n net.ipv4.tcp_wmem)"
cleanup() {
  [[ "$(sysctl -n net.ipv4.tcp_wmem)" == "${old_wmem}" ]] || sudo sysctl -q -w net.ipv4.tcp_wmem="${old_wmem}"
  sudo podman rm -f -t 0 pnb-observer >/dev/null 2>&1 || true; client_stop pasta; server_stop
}
trap cleanup EXIT
cleanup
server_start pasta rootless iperf3
client_start pasta rootless
for p in $(pgrep -u "$(id -u)" '^(pasta|passt)'); do taskset -acp 0 "${p}" >/dev/null; done
# container 啟動後才改：新的 network namespace 會複製主機的值，先改的話 client 也會一起變
if [[ -n ${TCP_WMEM:-} ]]; then sudo sysctl -q -w net.ipv4.tcp_wmem="${TCP_WMEM}"; fi
target="$(target_of pasta rootless)"
sleep 1
drops() { client_exec pasta rootless bash -c 'awk "/:/ && !/lo:/ {print \$1, \"tx_drop=\" \$13}" /proc/net/dev'; }
echo "== ${label}（iperf3 額外參數：${*:-無}；主機 tcp_wmem：$(sysctl -n net.ipv4.tcp_wmem | tr "\t" " ")；client tcp_wmem：$(client_exec pasta rootless cat /proc/sys/net/ipv4/tcp_wmem | tr "\t" " ")）"
echo "client 網卡，測試前：$(drops)"
sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" \
  -v /sys/kernel/debug:/sys/kernel/debug "localhost/pnb-observer:${BENCH_IMAGE_VERSION}-$(uname -r)" \
  timeout -s INT $((sec + 3)) bpftrace -e '
    kprobe:tcp_sendmsg /comm == "passt.avx2"/ {
      @want[tid] = arg2; @sk[tid] = arg0;
      @before[tid] = ((struct sock *)arg0)->sk_wmem_queued;
    }
    kretprobe:tcp_sendmsg /comm == "passt.avx2" && @want[tid]/ {
      $r = (int32)retval; $s = (struct sock *)@sk[tid]; $t = (struct tcp_sock *)$s;
      if ($r == -11 || ($r > 0 && (uint64)$r < @want[tid])) {
        @pasta_partial = count();
        if (@shown < 8) {
          @shown++;
          printf("送不完：要送 %d，送出 %d；sndbuf %d，佇列 %d -> %d；server 視窗 %d，未確認 %d，cwnd %d\n", @want[tid], $r,
            $s->sk_sndbuf, @before[tid], $s->sk_wmem_queued, $t->snd_wnd, $t->snd_nxt - $t->snd_una, $t->snd_cwnd);
        }
      } else if ($r > 0) { @pasta_complete = count(); }
      delete(@want[tid]); delete(@sk[tid]); delete(@before[tid]);
    }
    kprobe:tcp_retransmit_timer { @rto_timer = count(); }
    tracepoint:tcp:tcp_retransmit_skb { @retransmit = count(); }
    END { clear(@want); clear(@sk); clear(@before); clear(@shown); }' </dev/null >/tmp/pnb-bpf.$$ 2>&1 & obs=$!
for _ in $(seq 100); do grep -q Attaching /tmp/pnb-bpf.$$ && break; sleep 0.1; done
sleep 1
client_exec pasta rootless taskset -c "${CLIENT_CPU}" iperf3 -c "${target}" -4 -t "${sec}" -J "$@" >/tmp/pnb-iperf.$$
wait "${obs}" || true
echo "client 網卡，測試後：$(drops)"
grep -v '^$' /tmp/pnb-bpf.$$
python3 -I -c 'import json,sys
e=json.load(open(sys.argv[1]))["end"]
print("頻寬 %.2f Gbit/s，client 重傳 %s 次" % (e["sum_received"]["bits_per_second"]/1e9, e["sum_sent"]["retransmits"]))' /tmp/pnb-iperf.$$
rm -f /tmp/pnb-bpf.$$ /tmp/pnb-iperf.$$
