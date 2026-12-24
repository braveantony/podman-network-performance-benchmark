#@ host: local
#@ user: me
# rootless 每筆交易多出來的指令，是不是來自較深的 cgroup
bench/explain.sh depth 3 </dev/null
