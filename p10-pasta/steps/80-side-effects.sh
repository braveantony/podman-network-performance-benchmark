#@ host: local
#@ user: me
# server 暫停收資料時的 CPU、恢復後的速度、內容是否正確
L=~/.cache/pnb/passt-lab
for v in base poll window window-poll; do bench/pasta-risk.sh stall $L/$v </dev/null; done
