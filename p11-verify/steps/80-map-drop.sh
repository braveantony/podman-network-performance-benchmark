#@ host: local
#@ user: me
# 把流程對到實際封包：window 超過 send buffer
taskset -c 0 podman run -d --name server --network pasta -p 5201:5201 docker.io/nicolaka/netshoot iperf3 -s
taskset -c 0 podman run -d --name client --network pasta --cap-add NET_RAW docker.io/nicolaka/netshoot sleep infinity
podman exec -d client tcpdump -i any -s 120 -w /tmp/a.pcap port 5201
sleep 1
podman exec client iperf3 -c host.containers.internal -t 5
podman exec client pkill tcpdump
sleep 1
podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15'
# 前三次停頓，各看前 12 個和後 3 個封包
for n in $(podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15' -T fields -e frame.number | head -3); do echo "== 停頓在第 $n 個封包之前"; podman exec client tshark -r /tmp/a.pcap -Y "frame.number >= $((n-12)) && frame.number <= $((n+3))"; done
podman rm -f -t 0 server client
