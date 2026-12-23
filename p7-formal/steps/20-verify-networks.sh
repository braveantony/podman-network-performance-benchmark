#@ host: local
#@ user: me
# 重開機後確認每個單機情境都連得通
bench/networks.sh up </dev/null
bench/verify-networks.sh local </dev/null
