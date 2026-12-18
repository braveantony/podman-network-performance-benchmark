#!/usr/bin/env bash
# 用 asciinema 錄下一個步驟的命令和輸出，並轉出純文字版。
#   用法：host-setup/record.sh 10-remove-ubuntu-podman.sh
#   產出：casts-raw/<hostname>/10-remove-ubuntu-podman-<YYYYmmdd-HHMMSS>.{cast,txt}（原始版，不進 git）
#         casts/<代稱>/10-remove-ubuntu-podman-<YYYYmmdd-HHMMSS>.{cast,txt}（遮蔽版，可公開）
# 檔名帶時間戳記，重跑不會覆蓋前一次的錄影。
# 遮蔽版要有 host-setup/sanitize.local 才會產生；在沒有對照表的主機上錄的，
# 把 casts-raw/<hostname>/ 複製回有對照表的主機後執行 host-setup/sanitize.sh publish。
set -Eeuo pipefail

step=${1:?用法：record.sh <step-script>}
dir="$(cd "$(dirname "$0")" && pwd)"
out_dir="$(cd "${dir}/.." && pwd)/casts-raw/$(hostname -s)"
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
if [[ -r "${dir}/sanitize.local" ]]; then
  bash "${dir}/sanitize.sh" publish
else
  echo "注意：沒有 sanitize.local，未產生遮蔽版" >&2
fi
exit "${rc}"
