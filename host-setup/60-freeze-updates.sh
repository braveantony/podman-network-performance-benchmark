#!/usr/bin/env bash
# 步驟 6：測量期間暫停自動更新並鎖定 kernel，避免兩次開機用到不同版本，或更新在測量時佔用 CPU。
# 全部測完後執行 61-restore-updates.sh 恢復。
source "$(dirname "$0")/lib.sh"

banner "步驟 6：暫停自動更新、鎖定 kernel 版本"

section "目前狀態"
run systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service || true   # 已停用時回傳非 0
run_sh 'echo "鎖定中的套件：$(apt-mark showhold | xargs)"'
run_sh 'readlink /boot/vmlinuz; ls /boot/vmlinuz-*'

section "停用自動更新"
run sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service

section "等正在執行的套件更新結束"
# 停用 timer 不會中斷已經開始的更新；直接等它做完，不強制停止
for _ in $(seq 60); do
  [[ -z $(systemctl list-units --no-legend --state=active,activating apt-daily.service apt-daily-upgrade.service) ]] && ! pgrep -x 'apt|apt-get|dpkg|unattended-upgr' >/dev/null && break
  sleep 2
done
run_sh "! pgrep -a -x 'apt|apt-get|dpkg|unattended-upgr' && echo 沒有套件程式在執行"

section "鎖定 kernel 套件"
mapfile -t pkgs < <(dpkg-query -W -f '${db:Status-Status} ${Package}\n' 'linux-generic' 'linux-image-*' 'linux-headers-*' 'linux-modules-*' 2>/dev/null | awk '$1 == "installed" {print $2}')
run sudo apt-mark hold "${pkgs[@]}"
mkdir -p "${HOME}/.local/state/pnb"
printf '%s\n' "${pkgs[@]}" >"${HOME}/.local/state/pnb/held-packages"

section "確認"
run_sh 'for u in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do echo "$u $(systemctl is-enabled $u) $(systemctl is-active $u)"; done'
for u in apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service; do
  if systemctl -q is-active "${u}" || systemctl -q is-enabled "${u}"; then echo "!! ${u} 還會執行" >&2; exit 1; fi
done
[[ $(apt-mark showhold | grep -cxF -f "${HOME}/.local/state/pnb/held-packages") -eq ${#pkgs[@]} ]] || { echo "!! 有 kernel 套件沒有鎖定" >&2; exit 1; }
echo "OK：自動更新已暫停，${#pkgs[@]} 個 kernel 套件已鎖定"
