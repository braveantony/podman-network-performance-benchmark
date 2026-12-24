#@ host: local
#@ user: me
# 兩台重開機後，確認每個跨主機情境都連得通
echo "host-a $(uname -r)  host-b $(source bench/scenarios.sh; ssh -n -o BatchMode=yes "$HOST_B" uname -r)"
bench/networks.sh up </dev/null
bench/verify-networks.sh cross </dev/null
