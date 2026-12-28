#@ host: local
#@ user: me
# pasta 原因二：資料被丟掉，全部程式擠在同一顆 CPU
taskset -c 0 podman run -d --name server --network pasta -p 5201:5201 docker.io/nicolaka/netshoot iperf3 -s
taskset -c 0 podman run -d --name client --network pasta --cap-add NET_RAW docker.io/nicolaka/netshoot sleep infinity
podman exec -d client tcpdump -i any -s 120 -w /tmp/a.pcap port 5201
sleep 1
podman exec client iperf3 -c host.containers.internal -t 5
podman exec client pkill tcpdump
sleep 1
podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15'
# 取第 3 次停頓，看前後各一個封包
n=$(podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15' -T fields -e frame.number | sed -n 3p)
podman exec client tshark -r /tmp/a.pcap -Y "frame.number >= $((n-1)) && frame.number <= $((n+1))"
podman exec client nstat -az TcpExtTCPTimeouts
podman rm -f -t 0 server client
