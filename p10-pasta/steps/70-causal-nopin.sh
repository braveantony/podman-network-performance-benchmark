#@ host: local
#@ user: me
# 和 40-causal 相同的對照，pasta 不固定 CPU
export SEC=3 REPS=5 PIN=0
L=~/.cache/pnb/passt-lab
for v in base window poll window-poll; do PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
for v in window-poll poll window base; do PASTA_DIR=$L/$v bench/pasta-lab.sh full </dev/null; done
