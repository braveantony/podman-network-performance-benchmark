#!/usr/bin/env bash
# 步驟 0：把主機退回「使用 Ubuntu 套件庫 Podman」的起始狀態，
# 讓步驟 1、2 可以完整示範「移除舊版 → 安裝新版」。
# 只會刪除程式和設定，不會刪除 container、image 這些儲存資料。
source "$(dirname "$0")/lib.sh"

banner "步驟 0：退回 Ubuntu 套件庫的 Podman"

section "目前的 Podman"
run_sh 'command -v podman && podman --version || echo "podman: 沒有安裝"'

section "移除先前手動安裝在 /usr/local 的 Podman 堆疊"
if [[ -e /etc/apparmor.d/usr.local.bin.podman ]]; then
  run sudo apparmor_parser -R /etc/apparmor.d/usr.local.bin.podman
  run sudo rm -f /etc/apparmor.d/usr.local.bin.podman
fi
run_sh 'cd /usr/local/bin && sudo rm -fv podman podman-remote podmansh crun conmon pasta pasta.avx2 passt passt.avx2 passt-repair qrap'
run sudo rm -rfv /usr/local/libexec/podman /usr/local/lib/podman
run_sh 'sudo rm -fv /usr/local/lib/tmpfiles.d/podman.conf /usr/local/lib/libcrun.* /usr/local/include/libcrun.h'
run_sh 'sudo rm -fv /usr/local/lib/systemd/system/podman* /usr/local/lib/systemd/user/podman* /usr/local/lib/systemd/system-generators/podman-system-generator /usr/local/lib/systemd/user-generators/podman-user-generator'
run_sh 'sudo rm -f /usr/local/share/man/man1/podman* /usr/local/share/man/man1/crun.1 /usr/local/share/man/man1/pasta.1 /usr/local/share/man/man1/passt.1 /usr/local/share/man/man1/qrap.1 /usr/local/share/man/man5/podman* /usr/local/share/man/man5/quadlet.5 /usr/local/share/man/man7/podman*; echo "man pages 已刪除"'
run rm -rf "${HOME}/src/podman" "${HOME}/src/crun" "${HOME}/src/conmon" "${BUILD_DIR}"

section "移除先前手動寫的 /etc/containers 設定（保留 networks/）"
run_sh 'sudo rm -fv /etc/containers/containers.conf /etc/containers/containers.conf.bak-* /etc/containers/policy.json /etc/containers/registries.conf'
run_sh 'ls -la /etc/containers/ 2>/dev/null || echo "/etc/containers 不存在"'

section "安裝 Ubuntu 套件庫的 Podman"
run sudo apt-get update -qq
run sudo apt-get install -y podman

section "確認：現在是 Ubuntu 版的 Podman"
run_sh 'command -v podman; podman --version'
run_sh "dpkg -l | awk '/^ii/ && \$2 ~ /^(podman|crun|runc|conmon|netavark|aardvark-dns|passt|slirp4netns|buildah|catatonit|golang-github-containers-)/ {print \$2, \$3}'"
