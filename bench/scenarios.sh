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
FLENT_PORTS=20000-20063
CLIENT=pnb-client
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

is_published() { # 這個情境的 client 是否透過主機上發布的 port 連線
  case "$1" in pasta | x-pasta | x-bridge | x-bridge-j) return 0 ;; *) return 1 ;; esac
}

server_start() { # server_start <情境> <模式> [netperf|iperf3|sockperf|flent]
  local tool=${3:-netperf} args cmd ports p
  args=(--network "$(network_of "$1")")
  case "${tool}" in
    netperf)
      ports=("${CTRL_PORT}/tcp" "${DATA_PORT}-$((DATA_PORT + 3))/tcp" "${DATA_PORT}-$((DATA_PORT + 3))/udp")
      cmd=(netserver -D -4 -p "${CTRL_PORT}") ;;
    flent)
      # Flent 不能指定資料 port，netserver 會挑隨機 port。把隨機 port 限制在小範圍，才能全部發布。
      # UDP 延遲用 irtt：netperf 的 UDP_RR 在 Flent 裡會要求 server 綁定 client 看到的位址，經過 port 轉發就失敗。
      ports=("${CTRL_PORT}/tcp" "${FLENT_PORTS}/tcp" 2112/udp)
      cmd=(bash -c "irtt server -4 >/dev/null & exec netserver -D -4 -p ${CTRL_PORT}")
      if is_published "$1"; then args+=(--sysctl "net.ipv4.ip_local_port_range=${FLENT_PORTS/-/ }"); fi ;;
    iperf3)
      ports=(5201/tcp 5201/udp); cmd=(iperf3 -s -4) ;;
    sockperf)
      ports=(11111/udp); cmd=(sockperf server -p 11111) ;;
  esac
  if is_published "$1"; then
    for p in "${ports[@]}"; do args+=(-p "${p%/*}:${p}"); done
  fi
  # rootful 的 Podman 保留 port 時沒有設 SO_REUSEADDR，前一個測試在主機上留下的 TIME_WAIT（60 秒）會讓它啟動失敗
  if [[ $2 == rootful ]] && is_published "$1"; then
    local i
    for i in $(seq 91); do
      [[ -n $(ss -Htan state time-wait "( sport >= :${CTRL_PORT} and sport <= :$((DATA_PORT + 3)) ) or sport = :5201 or ( sport >= :${FLENT_PORTS%-*} and sport <= :${FLENT_PORTS#*-} )") ]] || break
      if ((i == 91)); then echo "等了 90 秒，port 還在 TIME_WAIT，仍然嘗試啟動" >&2; break; fi
      sleep 1
    done
  fi
  pm "$2" run -d --name "${SERVER}" "${args[@]}" "${BENCH_IMAGE}" \
    ${SERVER_CPU:+taskset -c "${SERVER_CPU}"} "${cmd[@]}" >/dev/null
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

# 以下給 runner 用：client container 先啟動再用 exec 執行，啟動時間不會算進測量。
client_start() { # client_start <情境> <模式>
  if [[ $1 == x-* ]]; then
    ssh -n -o BatchMode=yes "${HOST_B}" "sudo podman run -d --name ${CLIENT} --network host ${BENCH_IMAGE} sleep infinity" >/dev/null
  else
    pm "$2" run -d --name "${CLIENT}" --network "$(network_of "$1")" "${BENCH_IMAGE}" sleep infinity >/dev/null
  fi
}

client_exec() { # client_exec <情境> <模式> <命令...>
  local s=$1 mode=$2; shift 2
  if [[ ${s} == x-* ]]; then
    ssh -n -o BatchMode=yes "${HOST_B}" "sudo podman exec ${CLIENT} $(printf '%q ' "$@")"
  else
    pm "${mode}" exec "${CLIENT}" "$@" </dev/null
  fi
}

client_stop() { # client_stop <情境>
  if [[ $1 == x-* ]]; then
    ssh -n -o BatchMode=yes "${HOST_B}" "sudo podman rm -f -t 0 ${CLIENT}" >/dev/null 2>&1 || true
  else
    podman rm -f -t 0 "${CLIENT}" >/dev/null 2>&1 || true
    sudo podman rm -f -t 0 "${CLIENT}" >/dev/null 2>&1 || true
  fi
}
