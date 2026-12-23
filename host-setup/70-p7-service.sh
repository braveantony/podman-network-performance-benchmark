#!/usr/bin/env bash
# P7 用的 systemd user service。
#   70-p7-service.sh start 1     現在執行第 1 輪
#   70-p7-service.sh at-boot 2   下次開機後自動執行第 2 輪（會開啟 linger，未登入也能執行）
#   70-p7-service.sh remove      移除 service；linger 原本是關閉的話也一併關閉
set -Eeuo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
unit="${HOME}/.config/systemd/user/pnb-p7@.service"
state="${HOME}/.local/state/pnb"
install_unit() {
  mkdir -p "$(dirname "${unit}")" "${state}"
  cat >"${unit}" <<UNIT
[Unit]
Description=Podman network benchmark P7 round %i

[Service]
Type=oneshot
WorkingDirectory=${root}
# 開機後等 3 分鐘，讓其他開機工作結束
ExecStartPre=/bin/sh -c 'while [ "\$(cut -d. -f1 /proc/uptime)" -lt 180 ]; do sleep 5; done'
ExecStart=${root}/bench/p7-round.sh %i
TimeoutStartSec=infinity

[Install]
WantedBy=default.target
UNIT
  systemctl --user daemon-reload
}
case "${1:-}" in
  start) install_unit; systemctl --user start --no-block "pnb-p7@${2:?需要第幾輪}.service" ;;
  at-boot)
    install_unit
    [[ -e ${state}/linger-before ]] || loginctl show-user "$(id -un)" -p Linger --value >"${state}/linger-before"
    sudo loginctl enable-linger "$(id -un)"
    systemctl --user enable "pnb-p7@${2:?需要第幾輪}.service" ;;
  remove)
    systemctl --user disable 'pnb-p7@1.service' 'pnb-p7@2.service' 2>/dev/null || true
    rm -f "${unit}"; systemctl --user daemon-reload
    if [[ -e ${state}/linger-before && $(<"${state}/linger-before") == no ]]; then sudo loginctl disable-linger "$(id -un)"; fi ;;
  *) sed -n '2,6p' "$0" >&2; exit 2 ;;
esac
