#!/usr/bin/env bash
# P10：編譯對照用的 pasta，放在 ~/.cache/pnb/passt-lab/<名稱>/，不影響系統安裝的版本。
#   base         和系統安裝的同一個 commit，不改
#   window       本機連線也依送出緩衝區計算額度（避免丟資料）
#   poll         額度小於一個封包時持續檢查並通知 client（避免等計時器）
#   window-poll  兩個都改
#   dupack       丟資料時改送 3 次重複 ACK
#   upstream     上游 4f22a85（2026-12-23），不改；upstream-fix 再加上兩個修正
set -Eeuo pipefail
cd "$(dirname "$0")/.."; P="${PWD}/p10-pasta/patches"
source host-setup/versions.env
src="${BUILD_DIR}/passt"; lab="${HOME}/.cache/pnb/passt-lab"; up=4f22a85ab0d9559f92943775f746329f5b919867
mkdir -p "${lab}"
build() { # build <名稱> <commit> [patch]
  local d="${lab}/$1"
  rm -rf "${d}"; git clone -q --no-checkout --shared "${src}" "${d}"
  [[ $2 != "${up}" ]] || git -C "${d}" fetch -q git://passt.top/passt HEAD
  git -C "${d}" -c advice.detachedHead=false checkout -q "$2"
  [[ -z ${3:-} ]] || git -C "${d}" apply "${P}/$3.patch"
  make -C "${d}" passt pasta passt.avx2 pasta.avx2 >"${d}.log" 2>&1
  echo "$1：$(git -C "${d}" rev-parse --short HEAD) ${3:+加上 $3.patch}"
}
c="$(git -C "${src}" rev-parse HEAD)"
[[ ${PASST_VERSION##*.} == "${c:0:7}" ]]
pids=(); build base "$c" & pids+=($!)
for v in window poll window-poll dupack; do build "$v" "$c" "$v" & pids+=($!); done
build upstream "${up}" & pids+=($!); build upstream-fix "${up}" window-poll & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done
