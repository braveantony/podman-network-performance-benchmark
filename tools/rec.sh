#!/usr/bin/env bash
# 用 asciinema 錄下一個步驟檔的執行過程，並轉成 txt 存證。
#
# 用法：RUN_ID=$(date -u +%Y%m%dT%H%M%SZ) rec.sh <元件> <步驟檔>
#   - 存證位置：$EVIDENCE_ROOT/<元件>/evidence/<RUN_ID>/<步驟>.{cast,txt}
#     EVIDENCE_ROOT 預設是目前 git repo 的根目錄，不在 repo 裡時是目前目錄。
#   - 步驟檔開頭用 "#@ host:" 與 "#@ user:" 指定在哪台主機、以哪個帳號執行：
#       host 寫 local 代表本機，其他值以 ssh 連過去（要先設好 SSH 金鑰）。
#       user 寫 root 用 sudo；寫其他帳號用 sudo -iu；和目前帳號相同時直接執行。
#   - 同一個 RUN_ID 重跑同一步驟，存成 -a2、-a3…，不覆蓋舊的存證。
#   - 結束碼：步驟本身的結束碼；99 表示沒有執行到最後一行；98 表示有 PASS 判斷沒通過。
set -euo pipefail
: "${RUN_ID:?請設定 RUN_ID，例如 RUN_ID=\$(date -u +%Y%m%dT%H%M%SZ)}"
comp=$1 step=$2
root=${EVIDENCE_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}
host=$(sed -n 's/^#@ host: *//p' "$step"); user=$(sed -n 's/^#@ user: *//p' "$step")
[[ -n $host && -n $user ]] || { echo "$step 開頭缺少 #@ host: 或 #@ user:" >&2; exit 2; }

out=$root/$comp/evidence/$RUN_ID; mkdir -p "$out"
base=$out/$(basename "$step" .sh); n=1; name=$base
while [[ -e $name.cast ]]; do n=$((n+1)); name=$base-a$n; done

shell="bash -v -e -u -o pipefail -s"
if [[ $user == "$(id -un)" && $host == local ]]; then run=$shell
elif [[ $user == root ]]; then run="sudo $shell"
else run="sudo -iu $user $shell"; fi
[[ $host == local ]] || run="ssh -o BatchMode=yes $host '$run'"

script=$(mktemp); trap 'rm -f "$script"' EXIT
{ echo "EVIDENCE_DIR=$out"; grep -v '^#@' "$step"; } > "$script"
# 完成標記：只有真的執行到最後一行才會印出，抓出中途被吃掉或提早結束的情況
printf '\n: __STEP_COMPLETE__\n' >> "$script"

echo "### 步驟 $comp/$(basename "$step")  主機 $host  帳號 $user  RUN_ID $RUN_ID  第 $n 次" >&2
set +e
asciinema rec --headless --window-size 200x50 --return -q \
  -t "$comp/$(basename "$step") @ $host as $user ($RUN_ID #$n)" \
  -c "$run < '$script'" "$name.cast"
rc=$?
set -e

txt=$(mktemp -u).txt; asciinema convert -f txt "$name.cast" "$txt"
{ echo "# evidence: $comp/$(basename "$step") host=$host user=$user run=$RUN_ID attempt=$n converted=$(date -u +%FT%TZ)"
  cat "$txt"; } > "$name.txt"; rm -f "$txt"

if [[ $rc -eq 0 ]] && ! grep -q '^: __STEP_COMPLETE__' "$name.txt"; then
  rc=99; echo "INCOMPLETE: completion marker missing" >> "$name.txt"
fi
# 「條件 && echo PASS」失敗時 bash -e 不會中止，只能在這裡逐一核對
want=$(grep -c 'echo "PASS' "$step" || true); got=$(grep -c '^PASS' "$name.txt" || true)
if [[ $rc -eq 0 && $got -lt $want ]]; then
  rc=98; echo "FAILED CHECKS: $got of $want PASS assertions passed" >> "$name.txt"
fi
echo "exit=$rc" >> "$name.txt"
echo "### exit=$rc  存證：${name#$root/}.{cast,txt}" >&2
exit $rc
