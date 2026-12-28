#@ host: local
#@ user: me
# 直接量出等待的時間和原因
t=$(mktemp -d)
tl() { TRACE=$t/x SEC=5 bench/pasta-lab.sh full "$@" </dev/null; python3 -I analysis/pasta-gaps.py $t/x; }
tl
PIN=0 tl
tl -l 1K
echo "只修正丟資料的版本："
PASTA_DIR=~/.cache/pnb/passt-lab/window tl
rm -r $t
