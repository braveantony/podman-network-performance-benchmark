#@ host: local
#@ user: me
# 看 client 到 server 經過哪些 pasta 程式和連線
podman run -d --name server --network pasta -p 5201:5201 docker.io/nicolaka/netshoot iperf3 -s
podman run -d --name client --network pasta docker.io/nicolaka/netshoot sleep infinity
sleep 1
pgrep -af map-guest-addr
podman exec -d client iperf3 -c host.containers.internal -t 10
sleep 2
podman exec client ss -tnp
ss -tnp 'sport = :5201 or dport = :5201'
podman exec server ss -tnp
podman rm -f -t 0 server client
