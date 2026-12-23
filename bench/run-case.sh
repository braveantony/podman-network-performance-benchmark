#!/usr/bin/env bash
# 跑一組測試：啟動 server 和 client、暖機、測量，同時記錄 CPU，最後整理成 summary.json。
#
#   bench/run-case.sh --run <run-id> --scenario <情境> --mode <rootful|rootless> --test <測項> [選項]
#
# 測項和參數：
#   tcp_stream  --streams 1|2|4  --size <訊息 bytes>
#   tcp_rr      --streams 1|4    --size <請求／回應 bytes>
#   tcp_crr     --streams 1|4
#   udp_rr      --size <bytes>
#   iperf_tcp   --rate <Gbit/s，0 代表不限速>
#   iperf_udp   --rate <Gbit/s，0 代表不限速>
#   sockperf    --rate <每秒訊息數>  --size <bytes>
#   rrul        （Flent，前後各多 5 秒只量延遲）
# 其他選項：--rep <第幾次>  --duration <秒，預設 10>  --warmup <秒，預設 3>
#           --fwd-cpus <rootless 轉送程式可用的 CPU，預設 0，例如 0,3 或 0-3>
#
# 每組跑兩次負載：第一次量速度和延遲，只開 mpstat、pidstat；第二次 COST_SEC 秒才開 perf 量 cycles。
# perf 每秒取樣會讓單機 TCP_RR 慢 30%、大訊息頻寬少 14%（P6），不能和速度一起量。
#
# 輸出：results-raw/<run-id>/raw/<case-id>/；同一組已經存在就拒絕執行，不覆蓋。
# 結束碼：0 有效；3 測量完成但不符品質條件（例如 %steal 太高），要重測；其他為失敗。
set -Eeuo pipefail
# 同一時間只能有一個測試：container 名稱和 port 共用，同時跑也會互相搶 CPU。
# 用 flock -o 重新執行自己，鎖才不會被 rootless 的常駐程式繼承而一直佔住。
if [[ -z ${PNB_LOCKED:-} ]]; then
  rc=0
  PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@" || rc=$?
  if ((rc == 75)); then echo "另一個測試正在執行，這次不執行" >&2; fi
  exit "${rc}"
fi
cd "$(dirname "$0")/.."
SERVER_CPU=1; CLIENT_CPU=2; OBSERVER_CPU=3; IRQ_CPU=0; COST_SEC=8
source bench/scenarios.sh

run="" scenario="" mode="" test="" streams=1 size="" rate=0 rep=1 duration=10 warmup=3 fwd_cpus=${IRQ_CPU}
while (($#)); do
  case "$1" in
    --run | --scenario | --mode | --test | --streams | --size | --rate | --rep | --duration | --warmup)
      printf -v "${1#--}" %s "${2:?$1 需要值}"; shift 2 ;;
    --fwd-cpus) fwd_cpus="${2:?$1 需要值}"; shift 2 ;;
    *) sed -n '2,24p' "$0" >&2; exit 2 ;;
  esac
done
[[ ${run} && ${scenario} && ${mode} && ${test} ]] || { sed -n '2,24p' "$0" >&2; exit 2; }
[[ -n $(network_of "${scenario}") ]] || { echo "沒有這個情境：${scenario}" >&2; exit 2; }
((duration >= 3)) || { echo "--duration 至少 3 秒（頭尾各 1 秒不計入 CPU）" >&2; exit 2; }
supported "${scenario}" "${mode}" || { echo "${scenario} 不支援 ${mode}" >&2; exit 2; }

case "${test}" in
  tcp_stream) tool=netperf; size=${size:-16384} ;;
  tcp_rr | tcp_crr | udp_rr) tool=netperf; size=${size:-1} ;;
  iperf_tcp | iperf_udp) tool=iperf3 ;;
  sockperf) tool=sockperf; size=${size:-64}; [[ ${rate} != 0 ]] || rate=10000 ;;
  rrul) tool=flent ;;
  *) echo "沒有這個測項：${test}" >&2; exit 2 ;;
esac

for f in $(awk '$NF ~ /^virtio[0-9]+-(input|output)/ {sub(":", "", $1); print "/proc/irq/" $1 "/smp_affinity_list"}' /proc/interrupts); do
  [[ $(<"${f}") == "${IRQ_CPU}" ]] || { echo "網卡中斷沒有固定在 CPU ${IRQ_CPU}，先執行 host-setup/40-preflight.sh" >&2; exit 1; }
done

id="${scenario}_${mode}_${test}_n${streams}_s${size:-0}_r${rate}"
if [[ ${fwd_cpus} != "${IRQ_CPU}" ]]; then id+="_f${fwd_cpus}"; fi
id+="_rep${rep}"
out="${PWD}/results-raw/${run}/raw/${id}"
[[ ! -e ${out} ]] || { echo "已經有結果，不覆蓋：${out}" >&2; exit 1; }
mkdir -p "${out}"

obs_pids=()
cleanup() {
  sudo podman rm -f -t 0 pnb-observer >/dev/null 2>&1 || true
  if [[ ${scenario} == x-* ]]; then
    ssh -n -o BatchMode=yes "${HOST_B}" "sudo podman rm -f -t 0 pnb-observer" >/dev/null 2>&1 || true
  fi
  client_stop "${scenario}"; server_stop
}
trap cleanup EXIT
cleanup

server_start "${scenario}" "${mode}" "${tool}"
client_start "${scenario}" "${mode}"
# rootless 的轉送程式固定在 --fwd-cpus（PLAN 第 5 節）：pasta 執行時的名稱是 passt 或 passt.avx2，bridge 發布 port 用 rootlessport
if [[ ${mode} == rootless ]]; then
  mapfile -t fwd < <(pgrep -u "$(id -u)" '^(pasta|passt|rootlessport)' || true)
  for pid in "${fwd[@]}"; do taskset -acp "${fwd_cpus}" "${pid}" >/dev/null; done
  if is_published "${scenario}" && ((${#fwd[@]} == 0)); then echo "找不到 rootless 的轉送程式，無法固定 CPU" >&2; exit 1; fi
  for pid in "${fwd[@]}"; do echo "$(<"/proc/${pid}/comm") pid=${pid} cpu=$(taskset -cp "${pid}" | sed 's/.*: //')"; done >"${out}/forwarders.txt"
fi
target="$(target_of "${scenario}" "${mode}")"
mtu="$(server_mtu "${scenario}" "${mode}")"

load() { # load <秒數>：在 client 執行一次負載，輸出到 stdout
  local sec=$1 keys net_opts
  case "${tool}" in
    netperf)
      keys=THROUGHPUT,THROUGHPUT_UNITS,MEAN_LATENCY,P50_LATENCY,P90_LATENCY,P99_LATENCY,MAX_LATENCY,TRANSPORT_MSS,LOCAL_TRANSPORT_RETRANS,ELAPSED_TIME
      if [[ ${test} == tcp_stream ]]; then net_opts="-m ${size}"; else net_opts="-r ${size},${size}"; fi
      # 每條連線用自己的資料 port；全部成功才算成功
      client_exec "${scenario}" "${mode}" taskset -c "${CLIENT_CPU}" bash -c '
        pids=()
        for ((i = 0; i < $1; i++)); do
          netperf -H "$2" -4 -p "$3" -t "$5" -l "$6" -P 0 -- -P ",$(($4 + i))" $7 -k "$8" >/tmp/np.$i 2>&1 & pids+=($!)
        done
        rc=0; for p in "${pids[@]}"; do wait "$p" || rc=$?; done
        for ((i = 0; i < $1; i++)); do echo "INSTANCE=$i"; cat /tmp/np.$i; done; exit $rc' \
        _ "${streams}" "${target}" "${CTRL_PORT}" "${DATA_PORT}" "${test^^}" "${sec}" "${net_opts}" "${keys}" ;;
    iperf3)
      local args=(-c "${target}" -4 -t "${sec}" -J)
      if [[ ${test} == iperf_udp ]]; then args+=(-u -l 1400 -b "${rate}G"); elif [[ ${rate} != 0 ]]; then args+=(--fq-rate "${rate}G"); fi   # TCP 由 kernel 限速；用 -b 的話 client 會空轉
      if [[ ${rate} == 0 && ${test} == iperf_udp ]]; then args+=(-b 0); fi
      client_exec "${scenario}" "${mode}" taskset -c "${CLIENT_CPU}" iperf3 "${args[@]}" ;;
    sockperf)
      # 收和送是兩個 thread，共用一顆 CPU 會互相等待，P99.9 多出約 1 ms（P6），所以多給一顆
      client_exec "${scenario}" "${mode}" taskset -c "${CLIENT_CPU},${OBSERVER_CPU}" \
        sockperf under-load -i "${target}" -p 11111 --mps "${rate}" --msg-size "${size}" --reply-every 10 -t "${sec}" ;;
    flent)
      # 用內建的 rrul，只去掉 ICMP：host 網路的 container 沒有 ping 權限，而且經過 port 轉發時回 ping 的是主機不是 server
      client_exec "${scenario}" "${mode}" taskset -c "${CLIENT_CPU}" bash -c '
        cd /tmp && rm -f *.flent.gz
        tests=$(echo /opt/flent/lib/python3*/site-packages/flent/tests)
        sed "/(.Ping (ms) ICMP.,/,/}),/d" "$tests/rrul.conf" >"$tests/rrul_noicmp.conf"
        flent rrul_noicmp -l "$1" -H "$2" -D /tmp -t pnb >/tmp/flent.log 2>&1 || { cat /tmp/flent.log >&2; exit 1; }
        cat /tmp/flent.log >&2; gunzip -c *.flent.gz' _ "${sec}" "${target}" ;;
  esac
}

counters() { # 兩端 network namespace 的 TCP／UDP 計數器
  pm "${mode}" exec "${SERVER}" cat /proc/net/snmp /proc/net/netstat >"${out}/server-net.$1"
  client_exec "${scenario}" "${mode}" cat /proc/net/snmp /proc/net/netstat >"${out}/client-net.$1"
}

ok=0
for _ in 1 2 3 4 5; do   # 等 server 準備好
  if [[ ${tool} == flent ]]; then
    client_exec "${scenario}" "${mode}" bash -c 'irtt client -n -Q "$1" && exec netperf "${@:2}"' _ "${target}" -H "${target}" -4 -p "${CTRL_PORT}" -t TCP_RR -l 1 >"${out}/warmup.log" 2>&1 && ok=1 && break
  else
    load "${warmup}" >"${out}/warmup.log" 2>&1 && ok=1 && break
  fi
  sleep 0.5
done
((ok)) || { echo "暖機失敗，見 ${out}/warmup.log" >&2; tail -n 3 "${out}/warmup.log" >&2; exit 1; }
counters before

observe=${duration}
if [[ ${tool} == flent ]]; then observe=$((duration + 10)); fi
if [[ ${tool} == sockperf ]]; then observe=$((duration + 2)); fi   # sockperf 送訊息前有 2 秒內建暖機
OBS="localhost/pnb-observer:${BENCH_IMAGE_VERSION}"
# sockperf 的 client 也用 CPU 3，觀察工具每秒醒來會拉高 P99.9（35 -> 900 µs），所以只在頭尾各取一次
interval=1 count=${observe}
if [[ ${tool} == sockperf ]]; then interval=${observe} count=1; fi
sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" \
  -v "${out}:/out" "${OBS}-$(uname -r)" bash -c '
    touch /out/observer.ready
    LC_ALL=C mpstat -P ALL -o JSON "$1" "$2" >/out/mpstat.json &
    LC_ALL=C pidstat -u -w -h "$1" "$2" >/out/pidstat.txt &
    wait' _ "${interval}" "${count}" </dev/null >"${out}/observer.log" 2>&1 &
obs_pids+=($!)
if [[ ${scenario} == x-* ]]; then
  ssh -n -o BatchMode=yes "${HOST_B}" "sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus ${OBSERVER_CPU} \
    ${OBS}-\$(uname -r) env LC_ALL=C mpstat -P ALL -o JSON ${interval} ${count}" >"${out}/client-host-mpstat.json" 2>>"${out}/observer.log" &
  obs_pids+=($!)
fi
for _ in $(seq 100); do [[ -e ${out}/observer.ready ]] && break; sleep 0.05; done
[[ -e ${out}/observer.ready ]] || { echo "observer 沒有啟動，見 ${out}/observer.log" >&2; exit 1; }

started="$(date -u +%FT%TZ)"
load "${duration}" >"${out}/client.out" 2>"${out}/client.err" || { echo "測量失敗，見 ${out}/client.out、client.err" >&2; tail -n 3 "${out}/client.err" "${out}/client.out" >&2; exit 1; }
for p in "${obs_pids[@]}"; do wait "${p}" || { echo "observer 失敗，見 ${out}/observer.log" >&2; exit 1; }; done
counters after

# 第二次負載：只量 cycles
cost_observe=${COST_SEC}
if [[ ${tool} == flent ]]; then cost_observe=$((COST_SEC + 10)); fi
if [[ ${tool} == sockperf ]]; then cost_observe=$((COST_SEC + 2)); fi
sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" \
  -v "${out}:/out" "${OBS}-$(uname -r)" bash -c '
    touch /out/perf.ready; exec perf stat -a -A -x, -I 1000 -e cycles,instructions -o /out/perf-stat.csv sleep "$1"' _ "${cost_observe}" \
  </dev/null >>"${out}/observer.log" 2>&1 & perf_pid=$!
for _ in $(seq 100); do [[ -e ${out}/perf.ready ]] && break; sleep 0.05; done
[[ -e ${out}/perf.ready ]] || { echo "perf 沒有啟動，見 ${out}/observer.log" >&2; exit 1; }
load "${COST_SEC}" >"${out}/cost.out" 2>"${out}/cost.err" || { echo "量 cycles 的那次負載失敗，見 ${out}/cost.out、cost.err" >&2; tail -n 3 "${out}/cost.err" "${out}/cost.out" >&2; exit 1; }
wait "${perf_pid}" || { echo "perf 失敗，見 ${out}/observer.log" >&2; exit 1; }
sudo chown -R "$(id -u):$(id -g)" "${out}"; rm -f "${out}/observer.ready" "${out}/perf.ready"

python3 -I -c 'import json,sys
k=["id","run","scenario","mode","test","streams","size","rate","rep","duration","warmup","target","server_mtu","started_at","fwd_cpus","cost_duration"]
d=dict(zip(k,sys.argv[1:]))
for n in ("streams","size","rate","rep","duration","warmup","cost_duration"): d[n]=float(d[n] or 0); d[n]=int(d[n]) if d[n].is_integer() else d[n]
json.dump(d,sys.stdout,indent=2)' "${id}" "${run}" "${scenario}" "${mode}" "${test}" "${streams}" "${size}" "${rate}" "${rep}" \
  "${duration}" "${warmup}" "${target}" "${mtu}" "${started}" "${fwd_cpus}" "${COST_SEC}" >"${out}/case.json"
python3 -I bench/summarize.py case "${out}"
