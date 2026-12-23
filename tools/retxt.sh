#!/usr/bin/env bash
# 只從既有的 .cast 重新產生同名的 .txt，錄影本身不動。用於轉檔失敗的補救。
# 用法：retxt.sh <錄影檔.cast>
set -euo pipefail
cast=$1; txt=$(mktemp -u).txt
asciinema convert -f txt "$cast" "$txt"
{ echo "# evidence: regenerated-from=$(basename "$cast") at=$(date -u +%FT%TZ)"; cat "$txt"; } > "${cast%.cast}.txt"
rm -f "$txt"
