#!/usr/bin/env bash
# 步驟 3：驗證新版 Podman 在 rootless 和 rootful 下都能正常運作。
source "$(dirname "$0")/lib.sh"

IMG=docker.io/library/alpine:latest

cleanup() {
  local p
  for p in "podman" "sudo podman"; do
    $p rm -f vfy-srv >/dev/null 2>&1 || true
    $p network rm -f vfy-net >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

banner "步驟 3：驗證新版 Podman"

for P in "podman" "sudo podman"; do
  mode=$([[ "$P" == podman ]] && echo rootless || echo rootful)
  section "${mode}：版本與元件路徑"
  run_sh "$P info --format 'podman={{.Version.Version}}
runtime={{.Host.OCIRuntime.Path}}
conmon={{.Host.Conmon.Path}} ({{.Host.Conmon.Version}})
network={{.Host.NetworkBackend}} {{.Host.NetworkBackendInfo.Path}} ({{.Host.NetworkBackendInfo.Version}})
pasta={{.Host.Pasta.Executable}}
rootless={{.Host.Security.Rootless}}'"

  section "${mode}：bridge 網路 + aardvark-dns 名稱解析 + ping"
  run_sh "$P network create vfy-net"
  run_sh "$P run -d --name vfy-srv --network vfy-net ${IMG} sleep 120"
  run_sh "$P run --rm --network vfy-net ${IMG} ping -c 3 vfy-srv"
  cleanup

  section "${mode}：pasta 網路"
  if [[ "$mode" == rootless ]]; then
    run_sh "$P run --rm --network pasta ${IMG} sh -c 'wget -q -O /dev/null http://example.com && echo pasta 對外連線 OK'"
  else
    run_sh "$P run --rm --network pasta ${IMG} true 2>&1 || echo '（預期結果：rootful 不支援 pasta）'"
  fi
done

section "驗證完成"
echo "OK"
