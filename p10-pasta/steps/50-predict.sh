#@ host: local
#@ user: me
# 只用一個 pasta，讓 server 收得慢，應該也會卡住；修正後不會
export SEC=3 REPS=5
L=~/.cache/pnb/passt-lab
bench/pasta-lab.sh client </dev/null
SLOW_SERVER=1 bench/pasta-lab.sh none </dev/null
SLOW_SERVER=1 bench/pasta-lab.sh client </dev/null
SLOW_SERVER=1 PASTA_DIR=$L/window-poll bench/pasta-lab.sh client </dev/null
# 不改程式的避開方法
PIN=0 REPS=6 PASTA_OPTS=-T,5201 TARGET=127.0.0.1 bench/pasta-lab.sh full </dev/null
PIN=0 PASTA_OPTS=--mtu,1500 bench/pasta-lab.sh full </dev/null
PIN=0 bench/pasta-lab.sh full -w 64K </dev/null
PIN=0 bench/pasta-lab.sh full </dev/null
