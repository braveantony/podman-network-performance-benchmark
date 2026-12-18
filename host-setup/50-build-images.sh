#!/usr/bin/env bash
# 步驟 5（P1）：準備量測用的 bench image 和觀察用的 observer image。
#   bench：只在第一台 build，存成 images/out/ 的 archive；其他主機和 rootless 都從同一個
#          archive 載入，所以每個地方的 image ID 都相同。
#   observer：perf 要和 kernel 相符，每台用自己的 kernel 各自 build，只放在 rootful。
source "$(dirname "$0")/lib.sh"

ROOT="$(cd "${HOST_SETUP_DIR}/.." && pwd)"
BENCH="localhost/pnb-bench:${BENCH_IMAGE_VERSION}"
KREL="$(uname -r)"
OBSERVER="localhost/pnb-observer:${BENCH_IMAGE_VERSION}-${KREL}"
ARCHIVE="${ROOT}/images/out/pnb-bench-${BENCH_IMAGE_VERSION}.tar"

banner "步驟 5：準備 bench 和 observer image（P1）"

section "bench image（rootful）"
if [[ -f "${ARCHIVE}" ]]; then
  echo "已有 archive，直接載入（不重新 build）"
  run sudo podman load -i "${ARCHIVE}"
else
  run sudo podman build \
    --build-arg BASE_IMAGE="${BASE_IMAGE}" \
    --build-arg NETPERF_COMMIT="${NETPERF_COMMIT}" \
    --build-arg FLENT_VERSION="${FLENT_VERSION}" \
    -t "${BENCH}" "${ROOT}/images/bench"
  mkdir -p "$(dirname "${ARCHIVE}")"
  run sudo podman save --format oci-archive -o "${ARCHIVE}" "${BENCH}"
  run sudo chown "$(id -u):$(id -g)" "${ARCHIVE}"
fi
run_sh "sha256sum ${ARCHIVE}"

section "bench image（rootless，從同一個 archive 載入）"
run podman load -i "${ARCHIVE}"

section "observer image（rootful，kernel ${KREL}）"
run sudo podman build \
  --build-arg BASE_IMAGE="${BASE_IMAGE}" \
  --build-arg KERNEL_RELEASE="${KREL}" \
  --build-arg FLAMEGRAPH_COMMIT="${FLAMEGRAPH_COMMIT}" \
  -t "${OBSERVER}" "${ROOT}/images/observer"

section "bench 工具自我檢查"
run sudo podman run --rm "${BENCH}" bash -c 'set -euo pipefail
  netperf -V; iperf3 --version | head -1; sockperf --version 2>&1 | head -1
  flent --version; irtt version | head -1
  echo "--- ping（不需 NET_RAW）"
  ping -c 1 -W 1 127.0.0.1 | tail -1
  netserver -D -4 >/dev/null 2>&1 &
  sleep 1
  echo "--- loopback TCP_RR 3 秒（確認 P50／P99 延遲有值）"
  netperf -H 127.0.0.1 -t TCP_RR -l 3 -P 0 -- -o THROUGHPUT,P50_LATENCY,P99_LATENCY
  echo "--- super_netperf 2 條 TCP_STREAM 3 秒"
  super_netperf 2 -H 127.0.0.1 -t TCP_STREAM -l 3'

section "observer 工具自我檢查"
run sudo podman run --rm --privileged --pid=host --network=host "${OBSERVER}" bash -c 'set -euo pipefail
  perf --version; mpstat -V 2>&1 | head -1; bpftrace --version
  command -v flamegraph.pl stackcollapse-perf.pl
  echo "--- perf stat 1 秒（確認 PMU 可用）"
  perf stat -e cycles,instructions -a -- sleep 1 2>&1 | grep -E "cycles|instructions"'

section "rootless 也能 ping（ping_group_range）"
run podman run --rm "${BENCH}" bash -c 'set -euo pipefail; ping -c 1 -W 1 127.0.0.1 | tail -1'

section "image ID 比對（rootful 和 rootless 必須相同）"
rootful_id="$(sudo podman image inspect --format '{{.Id}}' "${BENCH}")"
rootless_id="$(podman image inspect --format '{{.Id}}' "${BENCH}")"
echo "rootful  ${BENCH} ${rootful_id}"
echo "rootless ${BENCH} ${rootless_id}"
run_sh "sudo podman image inspect --format '{{.Id}}  {{index .Labels \"pnb.kernel\"}}' ${OBSERVER}"
if [[ "${rootful_id}" != "${rootless_id}" ]]; then
  echo "!! rootful 和 rootless 的 bench image ID 不同" >&2
  exit 1
fi
echo "OK：bench image ID 一致（另一台主機跑完後也要是同一個 ID）"
