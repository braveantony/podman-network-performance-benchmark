#!/usr/bin/env bash
# 步驟 2：從上游安裝最新版 Podman 堆疊，全部放在 /usr/local。
#   podman、crun、conmon：從 GitHub release tag 的原始碼編譯
#   netavark、aardvark-dns：GitHub release 的官方執行檔（驗證 sha256）
#   pasta（passt）：從 passt.top 上游原始碼編譯（passt 不在 GitHub 上）
source "$(dirname "$0")/lib.sh"

banner "步驟 2：從上游安裝最新版 Podman 堆疊"
run cat "${HOST_SETUP_DIR}/versions.env"

section "安裝編譯與執行需要的 Ubuntu 套件"
run sudo apt-get update -qq
run sudo apt-get install -y --no-install-recommends \
  git make gcc pkg-config autoconf automake libtool python3 curl ca-certificates go-md2man \
  libgpgme-dev libseccomp-dev libsystemd-dev libsubid-dev libbtrfs-dev libglib2.0-dev \
  libjson-c-dev libyajl-dev libcap-dev \
  uidmap nftables iptables

section "Go 編譯器"
go_mod=$(curl -fsSL "https://raw.githubusercontent.com/containers/podman/${PODMAN_VERSION}/go.mod")
need_go=$(awk '$1=="go"{print $2; exit}' <<<"${go_mod}")
echo "podman ${PODMAN_VERSION} 需要 go ${need_go} 以上"
have_go=$(go env GOVERSION 2>/dev/null | sed 's/^go//' || true)
if [[ -n "${have_go}" ]] && [[ "$(printf '%s\n%s\n' "${need_go}" "${have_go}" | sort -V | head -1)" == "${need_go}" ]]; then
  echo "沿用已安裝的 go ${have_go}"
else
  run curl -fsSLo /tmp/go.tgz "https://go.dev/dl/${GO_VERSION}.linux-amd64.tar.gz"
  run sudo rm -rf /usr/local/go
  run sudo tar -C /usr/local -xzf /tmp/go.tgz
  run rm -f /tmp/go.tgz
fi
run go version

section "下載原始碼"
run rm -rf "${BUILD_DIR}"
run mkdir -p "${BUILD_DIR}"
cd "${BUILD_DIR}"
run git -c advice.detachedHead=false clone -q --depth 1 --branch "${PODMAN_VERSION}" https://github.com/containers/podman.git
run git -c advice.detachedHead=false clone -q --depth 1 --branch "${CRUN_VERSION}" https://github.com/containers/crun.git
run git -c advice.detachedHead=false clone -q --depth 1 --branch "${CONMON_VERSION}" https://github.com/containers/conmon.git
run git -c advice.detachedHead=false clone -q --depth 1 --branch "${PASST_VERSION}" git://passt.top/passt

section "編譯並安裝 crun ${CRUN_VERSION}"
cd "${BUILD_DIR}/crun"
run ./autogen.sh
run ./configure --prefix=/usr/local --quiet
run make -j"$(nproc)" -s
run sudo make -s install
run crun --version

section "編譯並安裝 conmon ${CONMON_VERSION}"
cd "${BUILD_DIR}/conmon"
run make -s
run sudo install -m 755 bin/conmon /usr/local/bin/conmon
run conmon --version

section "編譯並安裝 pasta（passt ${PASST_VERSION}）"
cd "${BUILD_DIR}/passt"
run make -j"$(nproc)" -s
run sudo make -s install prefix=/usr/local
run pasta --version

section "編譯並安裝 podman ${PODMAN_VERSION}"
cd "${BUILD_DIR}/podman"
run make -j"$(nproc)" BUILDTAGS="seccomp systemd libsubid"
run sudo env PATH="${PATH}" make install PREFIX=/usr/local
run podman --version

section "安裝 netavark ${NETAVARK_VERSION} 與 aardvark-dns ${AARDVARK_DNS_VERSION}（GitHub 官方執行檔）"
run sudo mkdir -p /usr/local/libexec/podman
for pair in "netavark:${NETAVARK_VERSION}" "aardvark-dns:${AARDVARK_DNS_VERSION}"; do
  name=${pair%%:*}; ver=${pair#*:}; dir=$(mktemp -d)
  run curl -fsSLo "${dir}/${name}.gz" "https://github.com/containers/${name}/releases/download/${ver}/${name}.gz"
  run curl -fsSLo "${dir}/sha256sum" "https://github.com/containers/${name}/releases/download/${ver}/sha256sum"
  run_sh "cd ${dir} && sha256sum -c --ignore-missing sha256sum"
  run gunzip "${dir}/${name}.gz"
  run sudo install -m 755 "${dir}/${name}" "/usr/local/libexec/podman/${name}"
  run "/usr/local/libexec/podman/${name}" --version
  rm -rf "${dir}"
done

section "寫入 /etc/containers 設定"
run sudo mkdir -p /etc/containers
run_sh "sudo tee /etc/containers/containers.conf >/dev/null <<'EOF'
[containers]
# 讓 rootless container 不需要 NET_RAW 也能 ping
default_sysctls = [\"net.ipv4.ping_group_range=0 0\"]

[engine]
conmon_path = [\"/usr/local/bin/conmon\"]
runtime = \"crun\"

[engine.runtimes]
crun = [\"/usr/local/bin/crun\"]
EOF"
run_sh "sudo tee /etc/containers/policy.json >/dev/null <<'EOF'
{\"default\": [{\"type\": \"insecureAcceptAnything\"}]}
EOF"
run_sh "sudo tee /etc/containers/registries.conf >/dev/null <<'EOF'
unqualified-search-registries = [\"docker.io\"]
EOF"
run_sh 'grep -H "" /etc/containers/containers.conf /etc/containers/policy.json /etc/containers/registries.conf'

section "AppArmor：允許 /usr/local/bin/podman 建立 user namespace（rootless 必要）"
run sysctl kernel.apparmor_restrict_unprivileged_userns
run_sh "sudo tee /etc/apparmor.d/usr.local.bin.podman >/dev/null <<'EOF'
abi <abi/4.0>,
include <tunables/global>

profile podman-local /usr/local/bin/podman flags=(unconfined) {
  userns,
  include if exists <local/usr.local.bin.podman>
}
EOF"
run sudo apparmor_parser -r /etc/apparmor.d/usr.local.bin.podman

section "systemd tmpfiles"
run sudo systemd-tmpfiles --create /usr/local/lib/tmpfiles.d/podman.conf

section "安裝結果"
run_sh 'for b in podman crun conmon pasta; do printf "%-8s %-28s %s\n" $b "$(command -v $b)" "$($b --version 2>&1 | grep -m1 -iE "version|pasta|[0-9]")"; done'
run_sh 'for b in netavark aardvark-dns; do printf "%-13s %s\n" $b "$(/usr/local/libexec/podman/$b --version)"; done'
