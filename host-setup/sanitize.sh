#!/usr/bin/env bash
# 把內部主機名稱、IP、帳號換成公開用代稱。
# 對照表在 host-setup/sanitize.local（不進 git），格式：真實值<TAB>代稱，一行一組。
#
#   sanitize.sh publish 把 casts-raw/、results-raw/ 底下的文字檔轉成 casts/、results/ 的遮蔽版；
#                       evidence-raw/<元件>/evidence/ 轉到 <元件>/evidence/
#                       （路徑也會遮蔽；已存在的不覆蓋；二進位檔和 raw/ 底下的逐次原始輸出不公開）
#   sanitize.sh check   檢查 git 追蹤和暫存的檔案裡還有沒有真實值，有就回傳 1
#   sanitize.sh tree    就地遮蔽目前目錄下的所有檔案和路徑（給 git filter-branch 用）
set -Eeuo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
export SANITIZE_MAP="${SANITIZE_MAP:-${dir}/sanitize.local}"
[[ -r "${SANITIZE_MAP}" ]] || { echo "錯誤：找不到對照表 ${SANITIZE_MAP}" >&2; exit 1; }

# 從 stdin 讀、遮蔽後寫到 stdout。真實值前面不能緊接英數字，避免誤換字的一部分。
sanitize_stream() {
  perl -pe '
    BEGIN {
      open my $m, "<", $ENV{SANITIZE_MAP} or die "$!";
      while (<$m>) { chomp; next if /^#/ || !/\t/; push @p, [split /\t/, $_, 2] }
    }
    for my $p (@p) { s/(?<![A-Za-z0-9])\Q$p->[0]\E/$p->[1]/g }
  '
}

real_values() { awk -F'\t' '!/^#/ && NF==2 {print $1}' "${SANITIZE_MAP}"; }

case "${1:-}" in
  publish)
    root="$(cd "${dir}/.." && pwd)"
    for kind in casts results evidence; do
      out="${root}/${kind}"
      if [[ ${kind} == evidence ]]; then out="${root}"; fi
      [[ -d "${root}/${kind}-raw" ]] || continue
      find "${root}/${kind}-raw" -mindepth 2 -type f ! -path '*/raw/*' -print0 | sort -z | while IFS= read -r -d '' src; do
        rel="${src#"${root}/${kind}-raw/"}"
        dst="${out}/$(sanitize_stream <<<"${rel}")"
        if [[ -e "${dst}" ]]; then continue; fi
        # 還在錄的 .cast 沒有對應的 .txt，先跳過，否則不完整的版本之後不會被覆蓋
        if [[ ${src} == *.cast && ! -e ${src%.cast}.txt ]]; then echo "還沒錄完，先跳過：${kind}-raw/${rel}" >&2; continue; fi
        if ! grep -qI . "${src}"; then echo "略過二進位檔：${kind}-raw/${rel}" >&2; continue; fi
        mkdir -p "$(dirname "${dst}")"
        sanitize_stream <"${src}" >"${dst}"
        echo "遮蔽版：${dst#"${root}/"}"
      done
    done
    ;;
  check)
    args=()
    while IFS= read -r v; do args+=(-e "${v}"); done < <(real_values)
    if git grep -n -I -F "${args[@]}" -- . ':!.gitignore' || git grep --cached -n -I -F "${args[@]}" -- . ':!.gitignore'; then
      echo "!! 上面的檔案還有內部資訊，不能公開" >&2
      exit 1
    fi
    echo "OK：git 追蹤的檔案裡沒有內部資訊"
    ;;
  tree)
    find . -path ./.git -prune -o -type f -print0 | while IFS= read -r -d '' f; do
      grep -qI . "${f}" || continue   # 跳過二進位檔
      tmp="$(mktemp)"; sanitize_stream <"${f}" >"${tmp}"; cat "${tmp}" >"${f}"; rm -f "${tmp}"
    done
    # 路徑名稱也要換，從最深的開始改
    find . -path ./.git -prune -o -mindepth 1 -print | sort -r | while IFS= read -r p; do
      new="$(dirname "${p}")/$(sanitize_stream <<<"$(basename "${p}")")"
      if [[ "${new}" != "${p}" ]]; then mv "${p}" "${new}"; fi
    done
    ;;
  *)
    sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
