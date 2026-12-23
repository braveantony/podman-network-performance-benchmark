#!/usr/bin/env bash
# 步驟 6 的還原：恢復自動更新，只解除 60-freeze-updates.sh 鎖定的套件。
source "$(dirname "$0")/lib.sh"

banner "恢復自動更新、解除 kernel 鎖定"
mapfile -t pkgs <"${HOME}/.local/state/pnb/held-packages"
run sudo apt-mark unhold "${pkgs[@]}"
run sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
run_sh 'for u in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do echo "$u $(systemctl is-enabled $u) $(systemctl is-active $u)"; done'
echo "OK：已恢復，執行前鎖定的 ${#pkgs[@]} 個套件都解除了"
