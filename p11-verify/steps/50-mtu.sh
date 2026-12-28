#@ host: local
#@ user: me
# MTU：每次寫 1 KB，比較平均每個封包多大
podman network create --opt mtu=1500 demo1500
podman run -d --name server --network demo1500 docker.io/nicolaka/netshoot iperf3 -s
podman run -d --name client --network demo1500 docker.io/nicolaka/netshoot sleep infinity
sleep 1
podman exec client iperf3 -c server -t 5 -l 1K
podman exec client ip -s link show eth0
podman rm -f -t 0 server client
podman network rm demo1500
podman network create --opt mtu=9000 demo9000
podman run -d --name server --network demo9000 docker.io/nicolaka/netshoot iperf3 -s
podman run -d --name client --network demo9000 docker.io/nicolaka/netshoot sleep infinity
sleep 1
podman exec client iperf3 -c server -t 5 -l 1K
podman exec client ip -s link show eth0
podman rm -f -t 0 server client
podman network rm demo9000
