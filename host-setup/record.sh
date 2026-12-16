#!/usr/bin/env bash
# 用 asciinema 錄下一個步驟的命令和輸出，並轉出純文字版。
#   用法：host-setup/record.sh 10-remove-ubuntu-podman.sh
#   產出：casts/<hostname>/10-remove-ubuntu-podman-<YYYYmmdd-HHMMSS>.cast
#         casts/<hostname>/10-remove-ubuntu-podman-<YYYYmmdd-HHMMSS>.txt
# 檔名帶時間戳記，重跑不會覆蓋前一次的錄影。
set -Eeuo pipefail

step=${1:?用法：record.sh <step-script>}
dir="$(cd "$(dirname "$0")" && pwd)"
out_dir="$(cd "${dir}/.." && pwd)/casts/$(hostname -s)"
mkdir -p "${out_dir}"
base="${out_dir}/${step%.sh}-$(date +%Y%m%d-%H%M%S)"

if [[ -e "${base}.cast" ]]; then
  echo "錯誤：${base}.cast 已經存在，不覆蓋" >&2
  exit 1
fi

rc=0
asciinema rec --headless --return \
  --window-size 160x45 \
  --idle-time-limit 2 \
  --title "$(hostname -s): ${step%.sh}" \
  --command "bash ${dir}/${step}" \
  "${base}.cast" || rc=$?

asciinema convert -f txt "${base}.cast" "${base}.txt"
echo "已錄影：${base}.cast"
echo "純文字：${base}.txt"
exit "${rc}"
