#@ host: local
#@ user: me
source bench/scenarios.sh
others() { sudo podman network ls --format '{{.Name}}'; podman network ls --format '{{.Name}}'; }
before=$(others | grep -v '^pnb-')
# 從乾淨狀態開始；down 只能刪 pnb- 開頭的網路
bench/networks.sh down
[[ -z $(bench/networks.sh status) ]] && echo "PASS: down 之後沒有測試網路"
bench/networks.sh up
bench/networks.sh up
bench/networks.sh status
[[ $(bench/networks.sh status | wc -l) -eq 7 ]] && echo "PASS: 7 個測試網路都存在，重複執行 up 沒有出錯"
[[ $(bench/networks.sh status | grep -cE 'mtu=(1500|9000)$') -eq 7 ]] && echo "PASS: 每個網路都明確指定 MTU"
[[ $(others | grep -v '^pnb-') == "$before" ]] && echo "PASS: 其他網路沒有被更動"
