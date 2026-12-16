#!/usr/bin/env bash
# 步驟 1：完全移除 Ubuntu 套件庫安裝的 Podman 相關套件。
# 只移除程式和設定；container、image 等儲存資料
# （~/.local/share/containers、/var/lib/containers）不會被刪除。
source "$(dirname "$0")/lib.sh"

export PKG_REGEX='^(podman|podman-[a-z-]+|crun|runc|conmon|netavark|aardvark-dns|passt|slirp4netns|buildah|skopeo|catatonit|tini|dumb-init|fuse-overlayfs|containernetworking-plugins|containers-common|golang-github-containers-[a-z-]+)$'

banner "步驟 1：完全移除 Ubuntu 套件庫的 Podman"

section "移除前：目前安裝的 Ubuntu 套件"
run_sh 'command -v podman && podman --version || echo "podman: 沒有安裝"'
echo "PKG_REGEX=${PKG_REGEX}"
run_sh 'dpkg-query -W -f="\${db:Status-Abbrev} \${Package} \${Version}\n" | awk "\$1 ~ /^(ii|rc)/ {print \$2, \$3}" | grep -E "$PKG_REGEX" || echo "（沒有相關套件）"'

section "停止 Podman 的 systemd 單元"
run_sh 'sudo systemctl disable --now podman.socket podman.service podman-auto-update.timer podman-restart.service 2>&1 || true'
run_sh 'systemctl --user disable --now podman.socket podman.service 2>&1 || true'

section "purge 所有相關套件"
mapfile -t PKGS < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 ~ /^(ii|rc)/ {print $2}' | grep -E "${PKG_REGEX}" || true)
if ((${#PKGS[@]})); then
  run sudo apt-get purge -y "${PKGS[@]}"
else
  echo "沒有需要移除的套件"
fi
run sudo apt-get autoremove --purge -y

section "清掉套件留下的目錄"
run_sh 'sudo rm -rfv /usr/lib/podman /usr/libexec/podman /usr/share/containers'

section "移除後檢查"
run_sh 'dpkg-query -W -f="\${db:Status-Abbrev} \${Package}\n" | awk "\$1 ~ /^(ii|rc)/ {print \$2}" | grep -E "$PKG_REGEX" || echo "OK：已經沒有任何 Ubuntu 的 Podman 相關套件"'
run_sh 'for b in podman crun runc conmon pasta passt netavark aardvark-dns; do p=$(command -v $b || true); echo "$b: ${p:-不存在}"; done'
run_sh 'ls /usr/lib/podman /usr/libexec/podman /usr/share/containers 2>&1 || true'
