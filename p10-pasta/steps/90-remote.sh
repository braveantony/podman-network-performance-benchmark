#@ host: local
#@ user: me
# client 用 pasta 連到另一台主機，原版和修正版交錯
export REPS=5
L=~/.cache/pnb/passt-lab
for v in $L/base $L/window-poll host $L/window-poll $L/base $L/poll $L/base $L/window-poll; do bench/pasta-risk.sh remote $v </dev/null; done
