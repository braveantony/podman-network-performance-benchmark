# shellcheck shell=bash
# 所有測試情境的定義。networks.sh、verify-networks.sh 和之後的 runner 都讀這份。

BENCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../host-setup/versions.env
source "${BENCH_DIR}/../host-setup/versions.env"
# shellcheck source=site.local.example
source "${BENCH_DIR}/site.local"

export PATH="/usr/local/bin:${PATH}"
BENCH_IMAGE="localhost/pnb-bench:${BENCH_IMAGE_VERSION}"
SERVER=pnb-server
CTRL_PORT=12865      # netserver 控制連線
DATA_PORT=12866      # netperf 資料連線（TCP 和 UDP）固定用這個 port，才能用 -p 發布

SCENARIOS_LOCAL=(host bridge bridge-j pasta macvlan ipvlan)
SCENARIOS_CROSS=(x-host x-bridge x-bridge-j x-pasta x-macvlan)

pm() { # pm <rootful|rootless> <podman 參數...>
  local mode=$1; shift
  if [[ ${mode} == rootful ]]; then sudo podman "$@"; else podman "$@"; fi
}

supported() { # supported <情境> <模式>
  case "$1:$2" in
    pasta:rootful | x-pasta:rootful) return 1 ;;
    macvlan:rootless | ipvlan:rootless | x-macvlan:rootless) return 1 ;;
  esac
}

network_of() { # 情境使用的 Podman 網路
  case "$1" in
    host | x-host) echo host ;;
    pasta | x-pasta) echo pasta ;;
    bridge | x-bridge) echo pnb-br1500 ;;
    bridge-j | x-bridge-j) echo pnb-br9000 ;;
    macvlan) echo pnb-macvlan ;;
    ipvlan) echo pnb-ipvlan ;;
    x-macvlan) echo pnb-xmacvlan ;;
  esac
}

expected_mtu() { # server 網卡應有的 MTU；host 模式沒有自己的網卡
  case "$1" in
    host | x-host) echo - ;;
    pasta | x-pasta) echo 65520 ;;
    bridge | x-bridge) echo 1500 ;;
    *) echo 9000 ;;
  esac
}

server_start() { # server_start <情境> <模式>
  local args=(--network "$(network_of "$1")")
  case "$1" in
    pasta | x-pasta | x-bridge | x-bridge-j)
      args+=(-p "${CTRL_PORT}:${CTRL_PORT}/tcp" -p "${DATA_PORT}:${DATA_PORT}/tcp" -p "${DATA_PORT}:${DATA_PORT}/udp") ;;
  esac
  pm "$2" run -d --name "${SERVER}" "${args[@]}" "${BENCH_IMAGE}" netserver -D -4 -p "${CTRL_PORT}" >/dev/null
}

server_stop() { # 兩種模式都清掉
  podman rm -f -t 0 "${SERVER}" >/dev/null 2>&1 || true
  sudo podman rm -f -t 0 "${SERVER}" >/dev/null 2>&1 || true
}

server_mtu() {
  [[ $(expected_mtu "$1") == - ]] && { echo -; return; }
  pm "$2" exec "${SERVER}" bash -c 'cat $(ls -d /sys/class/net/* | grep -v /lo$ | head -1)/mtu'
}

target_of() { # client 要連的位址（server 啟動後才查得到）
  case "$1" in
    host) echo 127.0.0.1 ;;
    pasta) echo 169.254.1.2 ;;   # pasta 裡代表主機的位址（host.containers.internal）
    x-host | x-bridge | x-bridge-j | x-pasta)
      ip -j -4 addr show "${PARENT_X}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)[0]["addr_info"][0]["local"])' ;;
    *) pm "$2" inspect "${SERVER}" --format "{{(index .NetworkSettings.Networks \"$(network_of "$1")\").IPAddress}}" ;;
  esac
}

client_run() { # client_run <情境> <模式> <命令...>；跨主機一律用 host-b 的 rootful host 網路
  local s=$1 mode=$2; shift 2
  if [[ ${s} == x-* ]]; then
    ssh -o BatchMode=yes "${HOST_B}" "sudo podman run --rm --network host ${BENCH_IMAGE} $(printf '%q ' "$@")" </dev/null
  else
    pm "${mode}" run --rm --network "$(network_of "${s}")" "${BENCH_IMAGE}" "$@" </dev/null
  fi
}
