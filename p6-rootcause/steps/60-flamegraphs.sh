#@ host: local
#@ user: me
# 火焰圖：CPU 時間花在哪裡
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" host rootful TCP_RR </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" host rootless TCP_RR </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" bridge-j rootful TCP_RR </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" macvlan rootful TCP_RR </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" pasta rootless TCP_RR </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" host rootful TCP_STREAM </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" host rootless TCP_STREAM </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" bridge-j rootful TCP_STREAM </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" macvlan rootful TCP_STREAM </dev/null
bench/flame.sh "results/${RUN_ID:-manual}-p6-flame" pasta rootless TCP_STREAM </dev/null
