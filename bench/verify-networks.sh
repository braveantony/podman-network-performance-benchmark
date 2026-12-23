#!/usr/bin/env bash
# 每個情境啟動 server 和 client，確認 TCP、UDP 都通，並核對 MTU。
# 對照組：server 停掉後，同一個 client 必須連不上，證明剛才真的是連到這個 server。
#   bench/verify-networks.sh local | cross
# 這裡只確認連得通，不是效能測量。
set -Eeuo pipefail
# 同一時間只能有一個測試：container 名稱和 port 共用，同時跑也會互相搶 CPU。
# 用 flock -o 重新執行自己，鎖才不會被 rootless 的常駐程式繼承而一直佔住。
if [[ -z ${PNB_LOCKED:-} ]]; then
  rc=0
  PNB_LOCKED=1 flock -n -o -E 75 /tmp/pnb-bench.lock "$0" "$@" || rc=$?
  if ((rc == 75)); then echo "另一個測試正在執行，這次不執行" >&2; fi
  exit "${rc}"
fi
source "$(dirname "$0")/scenarios.sh"
trap server_stop EXIT

case "${1:-}" in
  local) list=("${SCENARIOS_LOCAL[@]}") ;;
  cross) list=("${SCENARIOS_CROSS[@]}") ;;
  *) echo "用法：verify-networks.sh local | cross" >&2; exit 2 ;;
esac

probe() { # probe <情境> <模式> <位址> <TCP_RR|UDP_RR>；印出「每秒交易數,MSS」
  client_run "$1" "$2" timeout 8 netperf -H "$3" -4 -p "${CTRL_PORT}" -t "$4" -l 1 -P 0 \
    -- -P ",${DATA_PORT}" -o THROUGHPUT,TRANSPORT_MSS
}
positive() { [[ $1 =~ ^([0-9.]+), ]] && awk -v v="${BASH_REMATCH[1]}" 'BEGIN {exit !(v > 0)}'; }

# 確認「不支援」是真的：先把網路準備好，再確認 server 啟動失敗，或啟動了但 client 連不到
why_unsupported() {
  local s=$1 mode=$2 net err ip why
  net="$(network_of "${s}")"
  case "${s}" in
    macvlan | ipvlan)
      pm "${mode}" network create -d "${s}" -o parent="${PARENT_LOCAL}" --subnet 10.210.9.0/24 "${net}" >/dev/null ;;
    x-macvlan)
      pm "${mode}" network create -d macvlan -o parent="${PARENT_X}" --subnet "${XMACVLAN_SUBNET}" \
        --gateway "${XMACVLAN_GATEWAY}" --ip-range "${XMACVLAN_RANGE}" "${net}" >/dev/null ;;
  esac
  if err="$(server_start "${s}" "${mode}" 2>&1)"; then
    ip="$(target_of "${s}" "${mode}")"
    if probe "${s}" "${mode}" "${ip}" TCP_RR >/dev/null 2>&1; then why=""; else why="能啟動，但 client 連不到 ${ip}"; fi
  else
    why="啟動失敗，$(tail -1 <<<"${err}" | cut -c1-120)"
  fi
  server_stop
  if [[ ${net} != pasta ]]; then pm "${mode}" network rm -f "${net}" >/dev/null; fi
  if [[ -z ${why} ]]; then echo "!! ${s} ${mode} 非預期地可以使用"; return 1; fi
  printf '%-11s %-9s 不支援：%s\n' "${s}" "${mode}" "${why}"
}

# 跨主機 macvlan 用的是真實網段：範圍內只要有機器回應就停止，避免 IP 衝突
range_is_free() {
  local used
  used="$(python3 -I -c 'import ipaddress,sys; print(*ipaddress.ip_network(sys.argv[1]), sep="\n")' "${XMACVLAN_RANGE}" |
    xargs -P 64 -I{} sh -c 'ping -c1 -W1 {} >/dev/null 2>&1 && echo {} || true')"
  if [[ -n ${used} ]]; then echo "!! ${XMACVLAN_RANGE} 裡已有機器使用：${used}" >&2; return 1; fi
  echo "${XMACVLAN_RANGE} 沒有機器回應，可以使用"
}

server_stop
if [[ $1 == cross ]]; then range_is_free; fi
fail=0
printf '%-11s %-9s %-15s %-6s %-6s %-5s %-5s %s\n' 情境 模式 server MTU MSS TCP UDP 停掉後
for s in "${list[@]}"; do
  for mode in rootful rootless; do
    if ! supported "${s}" "${mode}"; then
      why_unsupported "${s}" "${mode}" || fail=1
      continue
    fi
    server_start "${s}" "${mode}"
    ip="$(target_of "${s}" "${mode}")"
    mtu="$(server_mtu "${s}" "${mode}")"
    tcp=""
    for _ in 1 2 3; do tcp="$(probe "${s}" "${mode}" "${ip}" TCP_RR 2>&1 | tail -1)" || true; positive "${tcp}" && break; sleep 1; done
    udp="$(probe "${s}" "${mode}" "${ip}" UDP_RR 2>&1 | tail -1)" || true
    server_stop
    if probe "${s}" "${mode}" "${ip}" TCP_RR >/dev/null 2>&1; then neg=仍連得上; else neg=連不上; fi
    t=失敗; u=失敗
    if positive "${tcp}"; then t=通; fi
    if positive "${udp}"; then u=通; fi
    printf '%-11s %-9s %-15s %-6s %-6s %-5s %-5s %s\n' "${s}" "${mode}" "${ip}" "${mtu}" "${tcp##*,}" "${t}" "${u}" "${neg}"
    if [[ ${t} != 通 || ${u} != 通 || ${neg} != 連不上 || ${mtu} != "$(expected_mtu "${s}")" ]]; then
      echo "  !! 不符預期（應有 MTU $(expected_mtu "${s}")）TCP=${tcp} UDP=${udp}"; fail=1
    fi
  done
done
exit "${fail}"
