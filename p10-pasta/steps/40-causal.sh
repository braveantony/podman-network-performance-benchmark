#@ host: local
#@ user: me
# 一次只改一個地方，兩輪順序相反
export SEC=3 REPS=5
L=~/.cache/pnb/passt-lab
for v in base window poll window-poll dupack; do PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
for v in window-poll poll window base; do PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
for v in base window-poll; do PIN=0 PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
for v in upstream upstream-fix; do PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
