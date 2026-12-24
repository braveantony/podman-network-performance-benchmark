#!/usr/bin/env bash
# P6：用對照實驗找原因。每個變體只改一個條件，交錯執行，印出中位數。
#   bench/explain.sh rr <次數>          rootless 和 host 為什麼比較慢（TCP_RR，1 byte）
#   bench/explain.sh sockperf <次數>    client 用 1 顆或 2 顆 CPU 時的尾端延遲
#   bench/explain.sh pacing <次數>      iperf3 兩種限速方式的 CPU 用量
#   bench/explain.sh observer <次數>    觀察工具會不會拖慢測試
#   bench/explain.sh depth <次數>       cgroup 層數對每筆交易指令數的影響
#   bench/explain.sh segments          1 KB 訊息時實際送出的封包大小
set -Eeuo pipefail
if [[ -n ${PNB_TRACE:-} ]]; then set -x; fi
if [[ -z ${PNB_LOCKED:-} ]]; then exec env PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@"; fi
cd "$(dirname "$0")/.."
SERVER_CPU=1; CLIENT_CPU=2; OBSERVER_CPU=3
source bench/scenarios.sh
what=$1; reps=${2:-5}
OBS="localhost/pnb-observer:${BENCH_IMAGE_VERSION}-$(uname -r)"
tmp="$(mktemp -d)"
cleanup() { sudo podman rm -f -t 0 pnb-observer >/dev/null 2>&1 || true; client_stop host; server_stop; }
trap 'cleanup; rm -rf "${tmp}"' EXIT
cleanup

observe() { # observe <秒> <輸出>：整台主機每顆 CPU 的 cycles
  sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" "${OBS}" \
    perf stat -a -A -x, -e cycles sleep "$1" </dev/null 2>"$2" >/dev/null
}
cycles() { awk -F, -v want="$2" '$1 ~ /^CPU/ && (want == "all" || $1 == "CPU" want) {n += $2} END {print n + 0}' "$1"; }
record() { # record <變體> <名稱=值...>
  local v=$1; shift; echo "${v} $*" >>"${tmp}/rows"; echo "  ${v}：$*"
}
report() {
  python3 -I - "${tmp}/rows" <<'P'
import collections, statistics, sys
g = collections.OrderedDict()
for line in open(sys.argv[1]):
    v, *kv = line.split()
    for x in kv:
        k, n = x.split("="); g.setdefault(v, collections.OrderedDict()).setdefault(k, []).append(float(n))
print("中位數（最小–最大）")
for v in sorted(g):
    print(f"  {v}：" + "，".join(f"{k} {statistics.median(n):,.1f}（{min(n):,.1f}–{max(n):,.1f}）" for k, n in g[v].items()))
P
}

rr_once() { # rr_once <變體> <模式> <server 參數> <client 參數> <位址；ip 代表查 server 的 IP>
  local v=$1 mode=$2 target=$5 tps
  cleanup
  # shellcheck disable=SC2086
  pm "${mode}" run -d --name "${SERVER}" $3 "${BENCH_IMAGE}" taskset -c "${SERVER_CPU}" netserver -D -4 -p "${CTRL_PORT}" >/dev/null
  # shellcheck disable=SC2086
  pm "${mode}" run -d --name "${CLIENT}" $4 "${BENCH_IMAGE}" sleep infinity >/dev/null
  if [[ ${target} == ip ]]; then target="$(target_of macvlan rootful)"; fi
  sleep 0.5
  local cmd=(pm "${mode}" exec "${CLIENT}" taskset -c "${CLIENT_CPU}" netperf -H "${target}" -4 -p "${CTRL_PORT}" -t TCP_RR -P 0)
  "${cmd[@]}" -l 2 </dev/null >/dev/null
  # 速度和 cycles 分兩次跑：perf 會拖慢 TCP_RR
  tps="$("${cmd[@]}" -l 10 -- -P ",${DATA_PORT}" -r 1,1 -k THROUGHPUT </dev/null | sed -n 's/^THROUGHPUT=//p')"
  "${cmd[@]}" -l 7 -- -P ",${DATA_PORT}" -r 1,1 -k THROUGHPUT </dev/null >"${tmp}/np" & local np=$!
  sleep 1; observe 5 "${tmp}/perf"; wait "${np}"
  record "${v}" "tps=${tps}" "kcycles每筆=$(python3 -I -c 'import sys; print(float(sys.argv[1])/5/float(sys.argv[2])/1000)' "$(cycles "${tmp}/perf" all)" "$(sed -n 's/^THROUGHPUT=//p' "${tmp}/np")")"
}

case "${what}" in
  depth)
    for r in $(seq "${reps}"); do for v in $(shuf -e rootful-預設 rootful-2層slice rootful-3層slice rootful-4層slice rootful-5層slice rootless-預設); do
      cleanup
      mode=${v%%-*}; opt=()
      case "${v}" in
        *2層*) opt=(--cgroup-parent=pnb-a.slice) ;;
        *3層*) opt=(--cgroup-parent=pnb-a-b.slice) ;;
        *4層*) opt=(--cgroup-parent=pnb-a-b-c.slice) ;;
        *5層*) opt=(--cgroup-parent=pnb-a-b-c-d.slice) ;;
      esac
      pm "${mode}" run -d --name "${SERVER}" --network host "${opt[@]}" "${BENCH_IMAGE}" taskset -c "${SERVER_CPU}" netserver -D -4 -p "${CTRL_PORT}" >/dev/null
      pm "${mode}" run -d --name "${CLIENT}" --network host "${opt[@]}" "${BENCH_IMAGE}" sleep infinity >/dev/null
      sleep 0.5
      levels="$(tr -cd / <"/proc/$(pm "${mode}" inspect -f '{{.State.Pid}}' "${SERVER}")/cgroup" | wc -c)"
      pm "${mode}" exec "${CLIENT}" taskset -c "${CLIENT_CPU}" netperf -H 127.0.0.1 -4 -p "${CTRL_PORT}" -t TCP_RR -P 0 -l 7 -- -P ",${DATA_PORT}" -r 1,1 -k THROUGHPUT </dev/null >"${tmp}/np" & np=$!
      sleep 1.5
      sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" "${OBS}" \
        perf stat -a -x, -e instructions,cycles sleep 4 </dev/null 2>"${tmp}/perf" >/dev/null
      wait "${np}"
      record "${v}" "cgroup層數=${levels}" $(python3 -I -c 'import sys
tps=float(sys.argv[2]); n={l.split(",")[2].split(":")[0]: float(l.split(",")[0]) for l in open(sys.argv[1]) if l.count(",")>3}
print("每筆指令=%.0f 每筆cycles=%.0f" % (n["instructions"]/4/tps, n["cycles"]/4/tps))' "${tmp}/perf" "$(sed -n 's/^THROUGHPUT=//p' "${tmp}/np")")
    done; done
    report ;;
  rr)
    deep="--cgroup-parent=pnb-a-b-c-d.slice"
    for r in $(seq "${reps}"); do
      echo "第 ${r} 輪"
      for v in $(shuf -e rootful-host rootless-host rootful-host-深層cgroup rootful-獨立lo rootless-獨立lo rootful-macvlan); do
        case "${v}" in
          rootful-host) rr_once "${v}" rootful "--network host" "--network host" 127.0.0.1 ;;
          rootless-host) rr_once "${v}" rootless "--network host" "--network host" 127.0.0.1 ;;
          rootful-host-深層cgroup) rr_once "${v}" rootful "--network host ${deep}" "--network host ${deep}" 127.0.0.1 ;;
          rootful-獨立lo) rr_once "${v}" rootful "--network pnb-br9000" "--network container:${SERVER}" 127.0.0.1 ;;
          rootless-獨立lo) rr_once "${v}" rootless "--network pnb-br9000" "--network container:${SERVER}" 127.0.0.1 ;;
          rootful-macvlan) rr_once "${v}" rootful "--network pnb-macvlan" "--network pnb-macvlan" ip ;;
        esac
      done
    done
    report ;;
  sockperf)
    server_start host rootful sockperf; client_start host rootful; sleep 1
    for r in $(seq "${reps}"); do
      for c in $(shuf -e 2 2,3); do for rate in 10000 50000; do
        client_exec host rootful taskset -c "${c}" sockperf under-load -i 127.0.0.1 -p 11111 --mps "${rate}" --msg-size 64 --reply-every 10 -t 10 >"${tmp}/sp" 2>&1
        record "client用CPU${c}-每秒${rate}" $(python3 -I -c 'import re,sys
p=dict(re.findall(r"percentile (\d+\.\d+) =\s+([\d.]+)",open(sys.argv[1]).read()))
print("p50="+p["50.000"],"p99="+p["99.000"],"p99.9="+p["99.900"])' "${tmp}/sp")
      done; done
    done
    report ;;
  pacing)
    for r in $(seq "${reps}"); do for s in $(shuf -e host bridge macvlan); do for how in $(shuf -e -- -b --fq-rate); do
      cleanup; server_start "${s}" rootful iperf3; client_start "${s}" rootful; sleep 1
      target="$(target_of "${s}" rootful)"
      client_exec "${s}" rootful taskset -c "${CLIENT_CPU}" iperf3 -c "${target}" -4 -t 10 -J "${how}" 3G >"${tmp}/ip" & ip=$!
      sleep 1; observe 8 "${tmp}/perf"; wait "${ip}"
      record "${s}${how}" "gbps=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["end"]["sum_received"]["bits_per_second"]/1e9)' "${tmp}/ip")" \
        "client的Mcycles每秒=$(($(cycles "${tmp}/perf" "${CLIENT_CPU}") / 8000000))" "全部Mcycles每秒=$(($(cycles "${tmp}/perf" all) / 8000000))"
    done; done; done
    report ;;
  observer)
    for r in $(seq "${reps}"); do for t in $(shuf -e ${TESTS:-TCP_RR TCP_CRR TCP_STREAM sockperf}); do
      cleanup
      if [[ ${t} == sockperf ]]; then server_start host rootful sockperf; else server_start host rootful netperf; fi
      client_start host rootful; sleep 1
      for o in $(shuf -e 無 mpstat pidstat perf每秒 perf只算總數 mpstat加pidstat 三個一起); do
        case "${o}" in
          無) obs=(sleep 9) ;;
          mpstat) obs=(mpstat -P ALL -o JSON 1 9) ;;
          pidstat) obs=(pidstat -u -w -h 1 9) ;;
          perf每秒) obs=(perf stat -a -x, -I 1000 -e cycles,instructions sleep 9) ;;
          mpstat加pidstat) obs=(bash -c 'mpstat -P ALL -o JSON 1 9 & pidstat -u -w -h 1 9 & wait') ;;
          三個一起) obs=(bash -c 'mpstat -P ALL -o JSON 1 9 & pidstat -u -w -h 1 9 & perf stat -a -x, -I 1000 -e cycles,instructions sleep 9 & wait') ;;
          perf只算總數) obs=(perf stat -a -e cycles sleep 9) ;;
        esac
        sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" "${OBS}" "${obs[@]}" </dev/null >/dev/null 2>&1 & op=$!
        sleep 1
        case "${t}" in
          sockperf)
            client_exec host rootful taskset -c "${CLIENT_CPU},${OBSERVER_CPU}" sockperf under-load -i 127.0.0.1 -p 11111 --mps 10000 --msg-size 64 --reply-every 10 -t 5 >"${tmp}/sp" 2>&1
            record "${t}-${o}" "p50微秒=$(awk '/percentile 50.000/ {print $NF}' "${tmp}/sp")" "p99微秒=$(awk '/percentile 99.000/ {print $NF}' "${tmp}/sp")" ;;
          *)
            m="-r 1,1"; if [[ ${t} == TCP_STREAM ]]; then m="-m 131072"; fi
            # shellcheck disable=SC2086
            record "${t}-${o}" "結果=$(client_exec host rootful taskset -c "${CLIENT_CPU}" netperf -H 127.0.0.1 -4 -p "${CTRL_PORT}" -t "${t}" -l 6 -P 0 -- ${m} -k THROUGHPUT | sed -n 's/^THROUGHPUT=//p')" ;;
        esac
        wait "${op}"
      done
    done; done
    report ;;
  segments)
    for s in bridge bridge-j; do for size in 1024 16384; do
      cleanup; server_start "${s}" rootful netperf; client_start "${s}" rootful; sleep 1
      target="$(target_of "${s}" rootful)"
      client_exec "${s}" rootful taskset -c "${CLIENT_CPU}" netperf -H "${target}" -4 -p "${CTRL_PORT}" -t TCP_STREAM -l 8 -P 0 -- -m "${size}" -k THROUGHPUT >"${tmp}/np" & np=$!
      sleep 2
      echo "== ${s}，訊息 ${size} bytes：client 每次交給網卡的資料大小"
      sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" -v /sys/kernel/debug:/sys/kernel/debug "${OBS}" \
        timeout -s INT 4 bpftrace -e 'tracepoint:net:net_dev_start_xmit /comm == "netperf" && args->len > 200/ { @bytes = hist(args->len); @avg = avg(args->len); }' </dev/null 2>&1 | grep -v '^$\|Attaching' || true
      wait "${np}"; cat "${tmp}/np"
    done; done ;;
  *) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
