#!/usr/bin/env bash
# P6：畫火焰圖，看 CPU 時間花在哪裡。
#   bench/flame.sh <輸出目錄> <情境> <模式> <TCP_RR|TCP_STREAM>
# 只收 CPU 0–2，而且只保留測試相關的程式，避免把主機上其他程式的名稱放進公開的圖。
set -Eeuo pipefail
if [[ -z ${PNB_LOCKED:-} ]]; then exec env PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@"; fi
cd "$(dirname "$0")/.."
SERVER_CPU=1; CLIENT_CPU=2; OBSERVER_CPU=3
source bench/scenarios.sh
mkdir -p "$1"; out="$(realpath "$1")"; s=$2 mode=$3 t=$4; name="${s}_${mode}_${t,,}"
[[ ! -e ${out}/${name}.svg ]] || { echo "已經有圖，不覆蓋：${out}/${name}.svg" >&2; exit 1; }
cleanup() { sudo podman rm -f -t 0 pnb-observer >/dev/null 2>&1 || true; client_stop "${s}"; server_stop; }
trap cleanup EXIT
cleanup
server_start "${s}" "${mode}" netperf; client_start "${s}" "${mode}"; sleep 1
if [[ ${mode} == rootless ]]; then for p in $(pgrep -u "$(id -u)" '^(pasta|passt|rootlessport)' || true); do taskset -acp 0 "${p}" >/dev/null; done; fi
target="$(target_of "${s}" "${mode}")"
opts="-r 1,1"; if [[ ${t} == TCP_STREAM ]]; then opts="-m 131072"; fi
# shellcheck disable=SC2086
client_exec "${s}" "${mode}" taskset -c "${CLIENT_CPU}" netperf -H "${target}" -4 -p "${CTRL_PORT}" -t "${t}" -l 12 -P 0 -- -P ",${DATA_PORT}" ${opts} -k THROUGHPUT >/dev/null & np=$!
sleep 2
sudo podman run --rm --name pnb-observer --privileged --pid=host --network=host --cpuset-cpus "${OBSERVER_CPU}" -v "${out}:/out" \
  "localhost/pnb-observer:${BENCH_IMAGE_VERSION}-$(uname -r)" bash -c '
    set -e -o pipefail
    perf record -q -C 0-2 -F 499 -g -o /tmp/p.data -- sleep 8 2>/dev/null
    perf script -i /tmp/p.data 2>/dev/null | /opt/FlameGraph/stackcollapse-perf.pl 2>/dev/null \
      | grep -E "^(netperf|netserver|passt|pasta|rootlessport|swapper|ksoftirqd)" | sed "s/^passt.avx2/pasta/" >/out/$1.folded
    grep -v "^swapper" /out/$1.folded | /opt/FlameGraph/flamegraph.pl --title "$1" --countname cycles >/out/$1.svg' _ "${name}" </dev/null
wait "${np}"
sudo chown "$(id -u):$(id -g)" "${out}/${name}".*
echo "== ${name}：$(awk '{n += $NF} END {print n}' "${out}/${name}.folded") cycles，各程式占比"
awk '{split($1, a, ";"); n[a[1]] += $NF; t += $NF} END {for (k in n) printf "  %s %.1f%%\n", k, 100 * n[k] / t}' "${out}/${name}.folded" | sort
