#@ host: local
#@ user: me
# 跨主機情境：TCP、UDP 都要通，MTU 要符合；server 停掉後必須連不上（對照組）
bench/verify-networks.sh cross </dev/null && echo "PASS: 跨主機情境全部符合預期"
