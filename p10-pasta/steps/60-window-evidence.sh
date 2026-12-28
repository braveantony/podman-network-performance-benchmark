#@ host: local
#@ user: me
# 停頓當下，client 以為的額度和 pasta 那端實際的額度；原始紀錄留在同一個目錄
tl() { TRACE=$EVIDENCE_DIR/60-trace-$1.txt SEC=5 bench/pasta-lab.sh full </dev/null; python3 -I analysis/pasta-gaps.py $EVIDENCE_DIR/60-trace-$1.txt; }
tl pin-1
tl pin-2
PIN=0 tl nopin-1
PIN=0 tl nopin-2
echo "只修正丟資料的版本："
PIN=0 PASTA_DIR=~/.cache/pnb/passt-lab/window tl nopin-window
