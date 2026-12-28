Subject: tcp: host-local bulk transfers stall for ~200 ms at a time when the receiver is slower than the sender

Hi,

Bulk TCP from a container using pasta to a service on the same host drops to
0.2-0.6 Gbit/s when the receiver is slower than the sender. With the changes
below, the same test reaches 20-23 Gbit/s. The diff is meant to show the
cause; I am not proposing it for merging as it is.

Tested with 2026_12_04.a39d958 and git 4f22a85, Linux 6.8, x86_64, 4 vCPUs,
Podman 6.2.1 rootless.

Reproducer
----------

    IMAGE=docker.io/networkstatic/iperf3
    podman run -d --name server --network pasta -p 5201:5201 $IMAGE iperf3 -s
    podman run --rm --network pasta $IMAGE iperf3 -c host.containers.internal -t 10

(host.containers.internal is 169.254.1.2, the address Podman passes as
--map-guest-addr.) With these commands I get 0.24 - 0.49 Gbit/s (3 runs). On
a second machine, with Ubuntu 26.04.1, Linux 7.0 and Podman 5.7.0, the result
was 0.29 Gbit/s (one run, with 19 retransmissions). I only traced the cause on
the first machine.

Two pasta instances are not required: with the server on the host network and a busy
loop on the server's CPU, throughput falls from 33-45 to 0.16-0.33 Gbit/s
(pasta pinned to one CPU).

What happens
------------

pasta is idle for about 98% of the transfer. There are two separate causes, both
in the instance on the sending side:

1. Small, non-zero windows are not updated. ACK_TO_TAP_DUE is only kept set if
   wnd_to_tap is zero. If we advertise a window smaller than one MSS, and
   everything is acknowledged, nothing makes us check again. The peer's window
   then grows, but the container is not told, and waits for its 200 ms
   persist timer. Example, read from both sockets when that timer fired:

     window known to the container:         1408 bytes (MSS 61440)
     tcpi_snd_wnd of pasta's own socket:    5368832 bytes, nothing unacked

2. For LOCAL connections, and low RTT destinations, the window is
   tcpi_snd_wnd, regardless of the space in the socket send buffer. sendmsg()
   is then short, the rest is dropped, and the container waits for its
   retransmission timeout (200 ms, often followed by another 400 ms).

How to check this without my scripts
------------------------------------

    IMAGE=docker.io/nicolaka/netshoot
    podman run -d --name server --network pasta -p 5201:5201 $IMAGE iperf3 -s
    podman run -d --name client --network pasta --cap-add NET_RAW $IMAGE sleep infinity
    podman exec -d client tcpdump -i any -s 120 -w /tmp/a.pcap port 5201
    podman exec client iperf3 -c host.containers.internal -t 5
    podman exec client pkill tcpdump
    podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15'
    podman exec client nstat -az TcpExtTCPTimeouts

This lists every packet sent after more than 150 ms of silence. For cause 1.,
they are marked [TCP Window Full], one about every 200 ms, and there are no
timeouts. One of them, with the packets before and after (addresses removed):

    619  0.424503  5201 -> 36968 [ACK] Win=31872
    620  0.628077  [TCP Window Full] 36968 -> 5201 Len=31872
    621  0.628209  5201 -> 36968 [ACK] Win=4423680

For cause 2., start both containers with "taskset -c 0 podman run ...": most
are now marked [TCP Retransmission], and I see 16 timeouts in 5 s. The capture
shows that data has to be sent again, not why pasta dropped it: that part
comes from the code and from the comparison below.

Cause 1. looks like the case described in cf1925fb7b77 ("tcp: Don't limit
window to less-than-MSS values, use zero instead"), and cause 2. like the one
in 920a479de40b ("tcp: Limit advertised window to available, not total sending
buffer size"). As far as I can see, neither applies to LOCAL or low RTT
connections, as those don't use tcp_wnd_from_sndbuf().

Results
-------

Gbit/s, 10 runs of 3 s each, a39d958 (measured with iperf3 3.16 from
my own image, not networkstatic/iperf3):

                              pasta not pinned    both pastas on one CPU
    unmodified                0.21 - 0.47         0.13 - 0.21
    1. fixed only             17.4 - 22.8         0.06 - 0.15
    2. fixed only             0.19 - 0.63         0.44 - 1.05
    both fixed                22.1 - 22.9         12.8 - 13.4

On 4f22a85, not pinned: 0.29 - 0.58 unmodified (5 runs), 20.4 - 22.9 with both
(10 runs). With networkstatic/iperf3, 3 runs each: 0.18 - 0.45 unmodified,
22.3 - 22.9 with both.

Neither is enough in every case. The table shows that 2. alone does not help
the unpinned case. If the receiver stops reading for 8 s and then resumes,
1 GiB arrives at 0.21 Gbit/s with only 1. fixed, and at 17 Gbit/s with only
2. or with both (one run each).

What I checked, and what I did not
----------------------------------

- 1 GiB of random data arrives intact, with the receiver stopped for 8 s.
- CPU usage of pasta while the receiver is stopped is about 1%, unchanged.
- I did not run the passt test suite, and did not test passt or vhost-user.
- I assume the LOCAL / low RTT shortcut is there for a reason. I did not
  measure what removing it costs to low RTT remote destinations.
- While the window is below one MSS, ACK_TO_TAP_DUE now takes precedence over
  ACK_FROM_TAP_DUE in tcp_timer_ctl(), as it already does for zero windows,
  so retransmissions to the container might be delayed. It also polls every
  RTT / 2 for as long as the window stays small. I did not test either with
  many connections or with bulk traffic in both directions.
- Request/response rates to another host were about 2% lower with the diff
  (median of 15 runs). I did not check whether that is noise.

Possibly related: from a container to another host on a 10 Gbit/s network, I
see 0.4 - 9.9 Gbit/s with retransmissions, against a steady 9.9 Gbit/s without
pasta. The diff does not solve that, and I have not looked for the cause.

Scripts, traces and logs:
https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta

(diff: p10-pasta/patches/upstream-proposal.patch)
