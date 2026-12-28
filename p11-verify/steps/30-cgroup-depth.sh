#@ host: local
#@ user: me
# cgroup 層數：只改層數，比較一問一答的速度
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c-d-e-f-g.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c-d-e-f-g.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
sudo taskset -c 1 podman run -d --name demo --network none --cgroup-parent demo-a-b-c-d-e-f-g.slice docker.io/nicolaka/netshoot fortio tcp-echo
sudo podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
sudo taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
sudo podman rm -f -t 0 demo
taskset -c 1 podman run -d --name demo --network none docker.io/nicolaka/netshoot fortio tcp-echo
podman inspect -f '{{.State.CgroupPath}}' demo
sleep 1
taskset -c 1 podman exec demo fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078 2>&1 | tail -1
podman rm -f -t 0 demo
sudo systemctl stop demo.slice
