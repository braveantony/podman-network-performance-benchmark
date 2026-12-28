#@ host: local
#@ user: me
# rootless 對外服務：看誰在接連線，以及它用掉多少 CPU 時間
podman run -d --name server --network podman -p 5201:5201 docker.io/nicolaka/netshoot iperf3 -s
sleep 1
ss -tlnp 'sport = :5201'
ps -C rootlessport -o pid,time,comm
podman run --rm --network host docker.io/nicolaka/netshoot iperf3 -c 127.0.0.1 -t 10
ps -C rootlessport -o pid,time,comm
podman rm -f -t 0 server
sudo podman run -d --name server --network podman -p 5201:5201 docker.io/nicolaka/netshoot iperf3 -s
sleep 1
sudo ss -tlnp 'sport = :5201'
ps -C rootlessport -o pid,time,comm || echo "沒有 rootlessport"
sudo podman rm -f -t 0 server
