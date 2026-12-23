#@ host: local
#@ user: me
# 對照組：該拒絕或作廢的情況，確實會被擋下
run=$(date -u +%Y%m%dT%H%M%SZ)-guards
rc_of() { local rc=0; "$@" </dev/null || rc=$?; echo "結束碼=$rc" >&2; LAST=$rc; }
case_args=(--run "$run" --scenario bridge --mode rootful --test tcp_rr --duration 3 --warmup 1)
rc_of bench/run-case.sh "${case_args[@]}"; [[ $LAST -eq 0 ]] && echo "PASS: 正常情況成功"
d=$(ls -d results-raw/"$run"/raw/*); before=$(cat "$d"/* | sha256sum)
rc_of bench/run-case.sh "${case_args[@]}"; [[ $LAST -ne 0 && $(cat "$d"/* | sha256sum) == "$before" ]] && echo "PASS: 重複執行被拒絕，舊結果沒有變"
rc_of bench/run-case.sh --run "$run" --scenario macvlan --mode rootless --test tcp_rr; [[ $LAST -eq 2 ]] && echo "PASS: 不支援的組合被拒絕"
rc_of flock -o /tmp/pnb-bench.lock bench/run-case.sh --run "$run" --scenario host --mode rootful --test tcp_rr --duration 3
[[ $LAST -eq 75 && ! -e results-raw/$run/raw/host_rootful_tcp_rr_n1_s1_r0_rep1 ]] && echo "PASS: 已有測試在跑時拒絕執行"
irq=$(awk '$NF ~ /^virtio[0-9]+-input/ {sub(":","",$1); print $1; exit}' /proc/interrupts)
echo 3 | sudo tee /proc/irq/$irq/smp_affinity_list
rc_of bench/run-case.sh --run "$run" --scenario host --mode rootful --test tcp_rr --duration 3
echo 0 | sudo tee /proc/irq/$irq/smp_affinity_list
[[ $LAST -eq 1 && ! -e results-raw/$run/raw/host_rootful_tcp_rr_n1_s1_r0_rep1 ]] && echo "PASS: 網卡中斷沒有固定時拒絕測量"
cp -r "$d" "results-raw/$run/fake-steal"
python3 -I -c 'import re,sys; p=sys.argv[1]; s=open(p).read(); open(p,"w").write(re.sub(r"\"steal\": [\d.]+", "\"steal\": 10.0", s))' "results-raw/$run/fake-steal/mpstat.json" </dev/null
rc_of python3 -I bench/summarize.py case "results-raw/$run/fake-steal"; [[ $LAST -eq 3 ]] && echo "PASS: %steal 太高的結果標記為作廢"
mv "results-raw/$run/fake-steal" "results-raw/$run/raw/fake-steal-control"
bench/run-case.sh --run "$run" --scenario pasta --mode rootless --test tcp_rr --duration 3 --warmup 1 </dev/null
bench/run-case.sh --run "$run" --scenario x-bridge-j --mode rootless --test tcp_rr --duration 3 --warmup 1 </dev/null
cat results-raw/"$run"/raw/*/forwarders.txt
[[ $(cat results-raw/"$run"/raw/pasta_*/forwarders.txt | grep -c 'passt.*cpu=0$') -ge 2 && $(cat results-raw/"$run"/raw/x-bridge-j_*/forwarders.txt | grep -c 'rootlessport.*cpu=0$') -ge 1 && -z $(cat results-raw/"$run"/raw/*/forwarders.txt | grep -v 'cpu=0$') ]] && echo "PASS: pasta 和 rootlessport 都固定在 CPU 0"
[[ -z $(podman ps -aq --filter name=pnb-) && -z $(sudo podman ps -aq --filter name=pnb-) ]] && echo "PASS: 測完沒有留下測試用的 container"
