#@ host: local
#@ user: me
# 把路徑拆開：每一段單獨跑都很快，接起來才慢
export SEC=3 REPS=5
for p in none client server full; do bench/pasta-lab.sh $p </dev/null; done
for p in client server full; do PIN=0 bench/pasta-lab.sh $p </dev/null; done
