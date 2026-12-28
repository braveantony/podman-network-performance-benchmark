---
title: 自己動手確認原因
---

# 自己動手確認原因

這一頁讓你不用相信我們，自己確認[為什麼會有差距](causes.md)寫的原因。

- **沒有腳本**：每一行都是常見工具的指令，直接看工具自己的輸出。
- **用公開的 image**：`docker.io/nicolaka/netshoot` 是別人做的網路工具包，不是我們做的。
- **不改系統設定**：只會建立測試用的 container 和網路，最後都有刪除的指令。

## 開始之前

- 主機要有 Podman。有 `sudo` 的指令需要管理者權限。
- 測試時不要同時執行其他很忙的程式，會影響結果。
- 指令會用到 `server`、`client`、`demo` 這三個 container 名稱，以及連接埠 5201 和 8078。先確認沒有同名的 container：

  ```bash
  podman ps -a
  sudo podman ps -a
  ```

每台主機的數字都不同，要比較的是同一台主機上前後的差別。

## pasta 沒有送 window update

**要確認的事**：傳輸時大部分時間都停著，因為 client 不知道已經可以繼續送。

會用到的 TCP 正式名詞，運作方式見[TCP 怎麼控制速度](tcp.mdx)：

- **window**：接收的一方告訴對方「我現在還願意收多少 bytes」。這裡是 client 的 pasta 告訴 client。兩個 container 各有一個 pasta，這一節和下一節說的都是 client 的那個。
- **window update**：window 變大後，通知對方新的數字。
- **MSS**：一個封包最多能裝多少資料。
- **send buffer**：資料送出去之前暫放的地方，下一節會用到。

1. 開一個 server，等別人傳資料過來：

   ```bash
   podman run -d --name server --network pasta -p 5201:5201 \
     docker.io/nicolaka/netshoot iperf3 -s
   ```

2. 開一個 client。`NET_RAW` 是抓封包需要的權限：

   ```bash
   podman run -d --name client --network pasta --cap-add NET_RAW \
     docker.io/nicolaka/netshoot sleep infinity
   ```

3. 開始抓封包，像監視器一樣錄下進出的資料：

   ```bash
   podman exec -d client tcpdump -i any -s 120 -w /tmp/a.pcap port 5201
   ```

4. 傳 5 秒資料，看速度：

   ```bash
   podman exec client iperf3 -c host.containers.internal -t 5
   ```

5. 停止抓封包：

   ```bash
   podman exec client pkill tcpdump
   ```

6. 請 Wireshark 的指令版 `tshark`，列出「前面停了超過 0.15 秒」的封包：

   ```bash
   podman exec client tshark -r /tmp/a.pcap -Y 'frame.time_delta > 0.15'
   ```

**怎麼看**：每行第一欄是封包編號，第二欄是時間（秒）。我們看到的時間是 0.21、0.42、0.63，大約每 0.2 秒才動一次。`[TCP Window Full]` 是 Wireshark 標的，意思是 client 已經把對方給的 window 用完了。

7. 挑一行，看它前後各一個封包。我們挑的是第 620 個，請換成你看到的編號：

   ```bash
   podman exec client tshark -r /tmp/a.pcap \
     -Y 'frame.number >= 619 && frame.number <= 621'
   ```

我們的執行結果如下。`169.254.1.2` 是 pasta，`198.18.6.22` 是 client。client 的 IP 是公開前換掉的假 IP，其他內容沒有改：

```output
  619   0.424503  169.254.1.2 → 198.18.6.22  TCP 66 5201 → 36968 [ACK] Seq=1 Ack=31731750 Win=31872 Len=0
  620   0.628077  198.18.6.22 → 169.254.1.2  TCP 31932 [TCP Window Full] 36968 → 5201 [PSH, ACK] Seq=31731750 Ack=1 Win=65536 Len=31872
  621   0.628209  169.254.1.2 → 198.18.6.22  TCP 66 5201 → 36968 [ACK] Seq=1 Ack=31763622 Win=4423680 Len=0
```

- **第 619 個**：`Win=31872` 就是 window，pasta 說只能再收 31,872 bytes，小於 MSS 的 61,440。
- **停了 0.2 秒**，沒有任何封包。
- **第 620 個**：client 等不下去，把這 31,872 bytes 送出去。
- **第 621 個**：pasta 回覆的 window 變成 4,423,680 bytes。client 主動送了，才知道 window 已經變大，中間沒有收到 window update。

每個數字對應 TCP 的哪一步，見[對照實際的執行結果](tcp.mdx#對照實際的執行結果)。

想用圖形介面看，可以把封包檔複製出來，用 [Wireshark](https://www.wireshark.org) 打開，在上方輸入 `frame.time_delta > 0.15`。檔案裡有你的主機 IP，不要公開。

```bash
podman cp client:/tmp/a.pcap .
```

做完後刪除：

```bash
podman rm -f -t 0 server client
```

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/10-pasta-window.txt)

## pasta 的 window 超過 send buffer

**要確認的事**：全部程式擠在同一顆 CPU 時，停頓的原因變成資料沒送到，要重送。

1. 用同一顆 CPU 開 server 和 client。`taskset -c 0` 的意思是只用第 0 顆 CPU：

   ```bash
   taskset -c 0 podman run -d --name server \
     --network pasta -p 5201:5201 \
     docker.io/nicolaka/netshoot iperf3 -s
   taskset -c 0 podman run -d --name client \
     --network pasta --cap-add NET_RAW \
     docker.io/nicolaka/netshoot sleep infinity
   ```

2. 重做上一節的第 3 到第 6 步。
3. 看 Linux 核心記錄了幾次「等太久，重送」：

   ```bash
   podman exec client nstat -az TcpExtTCPTimeouts
   ```

**怎麼看**：第 6 步大多變成 `[TCP Retransmission]`，意思是重送。我們的核心計數是 16 次，上一節是 0 次。

做完後刪除：

```bash
podman rm -f -t 0 server client
```

**看不到的部分**：封包只能證明資料沒送到、要重送，看不到 pasta 內部為什麼丟掉。「send buffer 放不下」是看程式碼，加上只改那個地方就改善，才確認的。

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/20-pasta-drop.txt)

### pasta 開發者自己的說明

pasta 的開發者在 2025 年 12 月處理過同類的問題，寫在修改紀錄裡：

- [window 小於 MSS 時，window update 和 window 為 0 時一樣重要](https://passt.top/passt/commit/?id=cf1925fb7b777d1b4dae4816f30af1fa5c6ebfa5)：否則傳送方可能完全停止傳送。
- [window 為 0 時不能停止檢查，否則 window update 會太晚送，明顯影響速度](https://passt.top/passt/commit/?id=28f413d0332c923f1a4a7a05359d90116cbcb4a3)。
- [window 要限制在 send buffer 剩下的空間](https://passt.top/passt/commit/?id=920a479de40b58a81178e5d6e96c0eed30b992d5)：說明裡寫的是非本機的連線。

從目前的程式碼看，第一項和第三項只用在另一條路上，同一台主機的連線沒有套用。第二項有套用，但只處理 window 是 0 的情況。

## rootless 一問一答比較慢

**要確認的事**：慢的原因是 container 被放在比較深的 cgroup，和網路無關。所以這裡完全不接網路，只在 container 裡自問自答。

1. 用 rootful 開一個 container，並看它放在哪一層：

   ```bash
   sudo taskset -c 1 podman run -d --name demo --network none \
     docker.io/nicolaka/netshoot fortio tcp-echo
   sudo podman inspect -f '{{.State.CgroupPath}}' demo
   ```

2. 一問一答 3 秒，看最後的 `qps`，也就是每秒幾次：

   ```bash
   sudo taskset -c 1 podman exec demo \
     fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078
   sudo podman rm -f -t 0 demo
   ```

3. 一樣用 rootful，只把它放深一點。其他都不變：

   ```bash
   sudo taskset -c 1 podman run -d --name demo --network none \
     --cgroup-parent demo-a-b-c-d-e-f-g.slice \
     docker.io/nicolaka/netshoot fortio tcp-echo
   sudo podman inspect -f '{{.State.CgroupPath}}' demo
   sudo taskset -c 1 podman exec demo \
     fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078
   sudo podman rm -f -t 0 demo
   ```

4. 換成 rootless：

   ```bash
   taskset -c 1 podman run -d --name demo --network none \
     docker.io/nicolaka/netshoot fortio tcp-echo
   podman inspect -f '{{.State.CgroupPath}}' demo
   taskset -c 1 podman exec demo \
     fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078
   podman rm -f -t 0 demo
   ```

**怎麼看**：路徑裡的 `/` 越多，代表放得越深。我們每種測 3 次，每秒次數是：

- rootful，預設位置：41,207 到 41,328
- rootful，放到和 rootless 一樣深（`--cgroup-parent demo-a-b-c.slice`）：39,573 到 40,485
- rootless，預設位置：39,563 到 40,197
- rootful，放得更深（第 3 步）：37,976 到 38,221

一樣深時，rootful 和 rootless 差不多。放得越深就越慢。

做完後刪除測試用的分組：

```bash
sudo systemctl stop demo.slice
```

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/30-cgroup-depth.txt)

## host 網路比較慢

**要確認的事**：host 網路的流量要經過主機的防火牆規則，container 自己的網路不用。

1. 看主機有幾行規則，再看獨立的 container 有幾行：

   ```bash
   sudo nft list ruleset | wc -l
   sudo podman run --rm --network none --cap-add NET_ADMIN \
     docker.io/nicolaka/netshoot nft list ruleset | wc -l
   ```

2. 用獨立的網路，一問一答 3 秒：

   ```bash
   sudo taskset -c 1 podman run -d --name demo --network none \
     docker.io/nicolaka/netshoot fortio tcp-echo
   sudo taskset -c 1 podman exec demo \
     fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078
   sudo podman rm -f -t 0 demo
   ```

3. 只把 `none` 換成 `host`，再測一次：

   ```bash
   sudo taskset -c 1 podman run -d --name demo --network host \
     docker.io/nicolaka/netshoot fortio tcp-echo
   sudo taskset -c 1 podman exec demo \
     fortio load -qps 0 -c 1 -t 3s tcp://127.0.0.1:8078
   sudo podman rm -f -t 0 demo
   ```

**怎麼看**：兩次都是連 `127.0.0.1`，差別在用的是誰的網路。我們每種測 3 次：

- 規則行數：主機 135 行，container 0 行
- 獨立的網路：每秒 41,203 到 41,378 次
- host 網路：每秒 37,979 到 38,363 次，約慢 8%

**看不到的部分**：這只證明用主機的網路比較慢，沒有證明是哪一條規則造成的。

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/40-host-rules.txt)

## 小資料在 MTU 1500 比較慢

**要確認的事**：每次寫 1 KB 時，MTU 1500 送出的封包比較小，所以要處理的封包比較多。

1. 建立 MTU 1500 的網路，開 server 和 client：

   ```bash
   podman network create --opt mtu=1500 demo1500
   podman run -d --name server --network demo1500 \
     docker.io/nicolaka/netshoot iperf3 -s
   podman run -d --name client --network demo1500 \
     docker.io/nicolaka/netshoot sleep infinity
   ```

2. 每次寫 1 KB，傳 5 秒：

   ```bash
   podman exec client iperf3 -c server -t 5 -l 1K
   ```

3. 看網卡送出多少 bytes、多少個封包：

   ```bash
   podman exec client ip -s link show eth0
   ```

4. 刪除，再把上面的 `1500` 都換成 `9000` 重做一次：

   ```bash
   podman rm -f -t 0 server client
   podman network rm demo1500
   ```

**怎麼看**：用第 3 步 `TX` 那兩行的 `bytes` 除以 `packets`，就是平均每個封包多大。我們的結果：

- MTU 1500：1,257,825,606 ÷ 1,152,621，約 1,091 bytes，速度 1.89 Gbit/s
- MTU 9000：2,906,450,933 ÷ 638,408，約 4,553 bytes，速度 4.58 Gbit/s

這裡沒有固定 CPU，所以平均大小和[原因頁](causes.md)的 7.9 KB 不同，但方向相同：MTU 1500 的封包比較小，也比較慢。

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/50-mtu.txt)

## rootless 對外服務比較花 CPU

**要確認的事**：rootless 對外開放連接埠時，多了一個叫 `rootlessport` 的程式在轉送資料。

1. 用 rootless 開 server，看是誰在等連線：

   ```bash
   podman run -d --name server --network podman -p 5201:5201 \
     docker.io/nicolaka/netshoot iperf3 -s
   ss -tlnp 'sport = :5201'
   ```

2. 記下 `rootlessport` 目前用掉的 CPU 時間：

   ```bash
   ps -C rootlessport -o pid,time,comm
   ```

3. 傳 10 秒資料，再看一次：

   ```bash
   podman run --rm --network host \
     docker.io/nicolaka/netshoot iperf3 -c 127.0.0.1 -t 10
   ps -C rootlessport -o pid,time,comm
   podman rm -f -t 0 server
   ```

4. 換成 rootful 比較：

   ```bash
   sudo podman run -d --name server --network podman -p 5201:5201 \
     docker.io/nicolaka/netshoot iperf3 -s
   sudo ss -tlnp 'sport = :5201'
   ps -C rootlessport -o pid,time,comm
   sudo podman rm -f -t 0 server
   ```

**怎麼看**：

- rootless：第 1 步看到 `rootlessport` 在等連線。傳 10 秒後，它的 CPU 時間從 0 秒變成 9 秒，幾乎用滿一顆 CPU。
- rootful：沒有這個程式，由 kernel 直接轉送。

如果主機上還有其他 rootless container 對外開放連接埠，第 2 步會看到不只一個 `rootlessport`，請看第 1 步列出的 `pid`。

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/60-rootlessport.txt)
