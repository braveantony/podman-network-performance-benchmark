#!/usr/bin/env bash
# P7 正式測量的一輪，由 systemd user service 執行，兩輪的執行環境才會相同。
#   bench/p7-round.sh <1|2|smoke>    smoke 只跑幾個短測試，確認 service 能正常執行
# 前一步失敗就停止，不會在環境不合格時測量。結果寫進 ~/.local/state/pnb/p7-round<N>.status。
set -Eeuo pipefail
cd "$(dirname "$0")/.."
round=${1:?用法：p7-round.sh <1|2|smoke>}
state="${HOME}/.local/state/pnb"; mkdir -p "${state}"
status="${state}/p7-round${round}.status"
[[ ! -e ${status} ]] || { echo "第 ${round} 輪已經執行過，見 ${status}" >&2; exit 1; }
export PATH="${HOME}/.local/bin:/usr/local/bin:${PATH}"
if [[ ${round} == smoke ]]; then export P7_PHASE=p7-smoke; fi
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)"; export RUN_ID
echo "running ${RUN_ID} boot=$(</proc/sys/kernel/random/boot_id)" >"${status}"
# preflight 只取樣 10 秒 %steal，偶發的干擾不該讓整輪停掉，最多試 3 次
rc=1
for _ in 1 2 3; do
  if tools/rec-publish.sh p7-formal p7-formal/steps/10-preflight.sh; then rc=0; break; fi
  sleep 60
done
if ((rc == 0)); then
  tools/rec-publish.sh p7-formal p7-formal/steps/20-verify-networks.sh p7-formal/steps/30-measure.sh || rc=$?
fi
echo "done rc=${rc} ${RUN_ID} boot=$(</proc/sys/kernel/random/boot_id)" >"${status}"
exit "${rc}"
