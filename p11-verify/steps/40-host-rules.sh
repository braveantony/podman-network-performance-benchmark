#@ host: local
#@ user: me
# 主機的網路規則：同樣走 lo，比較經過和不經過主機規則
sudo nft list ruleset | wc -l
sudo podman run --rm --network none --cap-add NET_ADMIN docker.io/nicolaka/netshoot nft list ruleset | wc -l
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network host docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network host docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network host docker.io/nicolaka/netshoot fortio tcp-echo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
