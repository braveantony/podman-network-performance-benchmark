#@ host: local
#@ user: me
# 單機情境：TCP、UDP 都要通，MTU 要符合；server 停掉後必須連不上（對照組）
bench/verify-networks.sh local </dev/null && echo "PASS: 單機情境全部符合預期"
