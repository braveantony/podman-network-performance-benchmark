#@ host: local
#@ user: me
# 單機 pasta 不限速時為什麼慢：看資料送不完的次數、重傳和逾時
bench/trace-pasta.sh 不限速 </dev/null
bench/trace-pasta.sh 限速 -b 3G </dev/null
bench/trace-pasta.sh 縮小client送出緩衝區 -w 64K </dev/null
# 只加大 pasta 的送出緩衝區，結束時還原主機設定
TCP_WMEM="4096 67108864 67108864" bench/trace-pasta.sh 加大pasta送出緩衝區 </dev/null
sysctl net.ipv4.tcp_wmem
