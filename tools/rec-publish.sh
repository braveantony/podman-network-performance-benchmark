#!/usr/bin/env bash
# 用 rec.sh 錄一個以上的步驟，原始存證放 evidence-raw/（不進 git），再產生可公開的遮蔽版。
#   用法：tools/rec-publish.sh <元件> <步驟檔...>
# 步驟檔寫「#@ user: me」代表目前的帳號，避免把真實帳號寫進 git。
# 沒有設定 RUN_ID 時用現在的 UTC 時間；某一步失敗就停止，但仍會產生遮蔽版。
set -euo pipefail
cd "$(dirname "$0")/.."
comp=$1; shift
export RUN_ID="${RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" EVIDENCE_ROOT="${PWD}/evidence-raw"
tmp="$(mktemp -d)"; trap 'rm -rf "${tmp}"' EXIT
rc=0
for step in "$@"; do
  copy="${tmp}/$(basename "${step}")"
  sed "s/^#@ user: me$/#@ user: $(id -un)/" "${step}" >"${copy}"
  tools/rec.sh "${comp}" "${copy}" || { rc=$?; break; }
done
bash host-setup/sanitize.sh publish
exit "${rc}"
