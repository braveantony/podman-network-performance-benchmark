#!/usr/bin/env bash
# 建立或刪除測試用的 Podman 網路。可以重複執行。只處理 pnb- 開頭的網路。
#   bench/networks.sh up | down | status
set -Eeuo pipefail
source "$(dirname "$0")/scenarios.sh"

ensure() { # ensure <模式> <名稱> <network create 參數...>
  local mode=$1 name=$2; shift 2
  if pm "${mode}" network exists "${name}"; then
    echo "已存在  ${mode} ${name}"
  else
    pm "${mode}" network create "$@" "${name}" >/dev/null
    echo "已建立  ${mode} ${name}"
  fi
}

up() {
  local mode
  # MTU 一定要指定：Podman 6 的 bridge 預設跟著預設路由的網卡，rootful 和 rootless 會不同。
  for mode in rootful rootless; do
    ensure "${mode}" pnb-br1500 -d bridge -o mtu=1500 --subnet 10.210.1.0/24
    ensure "${mode}" pnb-br9000 -d bridge -o mtu=9000 --subnet 10.210.2.0/24
  done
  ensure rootful pnb-macvlan -d macvlan -o parent="${PARENT_LOCAL}" -o mtu=9000 --subnet 10.210.3.0/24
  ensure rootful pnb-ipvlan -d ipvlan -o parent="${PARENT_LOCAL}" -o mode=l2 -o mtu=9000 --subnet 10.210.4.0/24
  ensure rootful pnb-xmacvlan -d macvlan -o parent="${PARENT_X}" -o mtu=9000 \
    --subnet "${XMACVLAN_SUBNET}" --gateway "${XMACVLAN_GATEWAY}" --ip-range "${XMACVLAN_RANGE}"
}

down() {
  local mode name
  server_stop
  for mode in rootful rootless; do
    for name in $(pm "${mode}" network ls --format '{{.Name}}' | grep '^pnb-' || true); do
      pm "${mode}" network rm "${name}" >/dev/null
      echo "已刪除  ${mode} ${name}"
    done
  done
}

status() {
  local mode name
  for mode in rootful rootless; do
    for name in $(pm "${mode}" network ls --format '{{.Name}}' | grep '^pnb-' || true); do
      pm "${mode}" network inspect "${name}" --format \
        "${mode} {{.Name}} driver={{.Driver}} parent={{.NetworkInterface}} subnet={{range .Subnets}}{{.Subnet}}{{end}} mtu={{index .Options \"mtu\"}}"
    done
  done
}

case "${1:-}" in
  up | down | status) "$1" ;;
  *) sed -n '2,3p' "$0" >&2; exit 2 ;;
esac
