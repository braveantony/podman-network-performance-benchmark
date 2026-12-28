# 同一台主機上用 pasta 大量傳輸時，會反覆停住約 200 毫秒

這是 [upstream-report.md](upstream-report.md) 的中文版，給自己人閱讀。要寄給 `pasta` 開發者的是英文版，目前還沒寄出。

## 問題

container 用 `pasta` 連到同一台主機上的服務，大量傳輸時，只要接收端比傳送端慢，速度就會掉到 0.2–0.6 Gbit/s。

套用下面的修改後，同樣的測試可以到 20–23 Gbit/s。這份修改是用來說明原因，不是請對方直接採用。

測試環境：

- `pasta`：2026_12_04.a39d958，以及 git 版本 4f22a85
- Linux 6.8，x86_64，4 vCPU
- Podman 6.2.1，rootless

## 重現方法

```bash
IMAGE=docker.io/networkstatic/iperf3
podman run -d --name server --network pasta -p 5201:5201 $IMAGE iperf3 -s
podman run --rm --network pasta $IMAGE iperf3 -c host.containers.internal -t 10
```

- `docker.io/networkstatic/iperf3`：公開的 iperf3 image，任何人都能下載。
- `host.containers.internal`：在 container 裡代表這台主機，對應 `169.254.1.2`，也就是 Podman 用 `--map-guest-addr` 傳給 `pasta` 的位址。

用這些指令實測的結果：

- 上面的測試環境：0.24–0.49 Gbit/s（3 次）
- 另一台主機（Ubuntu 26.04.1、Linux 7.0、Podman 5.7.0）：0.29 Gbit/s（1 次，有 19 次重傳）

追蹤原因只在第一台做過，第二台只確認速度同樣很慢。

不一定要兩個 `pasta` 才會發生。server 直接用主機網路，再用一個忙碌的程式佔用 server 的 CPU，速度也會從 33–45 掉到 0.16–0.33 Gbit/s（`pasta` 固定在一顆 CPU 上）。

## 原因

傳輸過程中，`pasta` 約 98% 的時間沒有在傳資料。原因有兩個，都在傳送端的 `pasta`。

先說明 TCP 的正式名詞：

- **window**（接收視窗）：接收的一方告訴對方「我現在還願意收多少 bytes」。這裡是 `pasta` 告訴 container。
- **window update**：window 變大後，通知對方新的數字。
- **MSS**：一個封包最多能裝多少資料。
- **send buffer**（傳送緩衝區）：資料送出去之前暫放的地方。

### 原因一：window 變大了，卻沒有送 window update

- `pasta` 只有在 window 是 0 時，才會持續檢查 window 有沒有變大（保留 `ACK_TO_TAP_DUE`）。
- window 小於 MSS 但不是 0，而且資料都已確認收到時，就不會再檢查。
- 之後 window 變大，container 卻不知道，只能等自己約 200 毫秒的 persist timer 到期，再主動送資料。

計時器到期時，實際讀到的數值：

- container 知道的 window：1,408 bytes（MSS 是 61,440）
- `pasta` 自己的 socket 的 window（`tcpi_snd_wnd`）：5,368,832 bytes，而且沒有等待確認的資料

### 原因二：window 超過 send buffer，資料被丟掉

- 連到同一台主機（`LOCAL`）或延遲很低的目的地時，`pasta` 直接把 `tcpi_snd_wnd` 當作 window，沒有看自己的 send buffer 還剩多少空間。
- 空間不夠時，`sendmsg()` 只能送出一部分，剩下的被丟掉。
- container 要等 RTO（retransmission timeout）到期才會重送：先等 200 毫秒，常常接著再等 400 毫秒。

## 自己動手確認

不用相信我們，也不用我們的腳本。下面每一行都是常見工具的指令，`docker.io/nicolaka/netshoot` 是別人做的公開網路工具包。

其他網路的原因，見[自己動手確認原因](https://braveantony.github.io/podman-network-performance-benchmark/verify)。

### pasta 沒有送 window update

**要確認的事**：傳輸時大部分時間都停著，因為 client 不知道已經可以繼續送。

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

我們的輸出，省略了 IP 和部分欄位：

```text
619  0.424503  5201 → 36968 [ACK] Win=31872
620  0.628077  [TCP Window Full] 36968 → 5201 Len=31872
621  0.628209  5201 → 36968 [ACK] Win=4423680
```

- **第 619 個**：`Win=31872` 就是 window，pasta 說只能再收 31,872 bytes，小於 MSS 的 61,440。
- **停了 0.2 秒**，沒有任何封包。
- **第 620 個**：client 等不下去，把這 31,872 bytes 送出去。
- **第 621 個**：pasta 回覆的 window 變成 4,423,680 bytes。client 主動送了，才知道 window 已經變大，中間沒有收到 window update。

想用圖形介面看，可以把封包檔複製出來，用 [Wireshark](https://www.wireshark.org) 打開，在上方輸入 `frame.time_delta > 0.15`。檔案裡有你的主機 IP，不要公開。

```bash
podman cp client:/tmp/a.pcap .
```

做完後刪除：

```bash
podman rm -f -t 0 server client
```

[我們的完整紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/10-pasta-window.txt)

### pasta 的 window 超過 send buffer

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

#### pasta 開發者自己的說明

pasta 的開發者在 2025 年 12 月處理過同類的問題，寫在修改紀錄裡：

- [window 小於 MSS 時，window update 和 window 為 0 時一樣重要](https://passt.top/passt/commit/?id=cf1925fb7b777d1b4dae4816f30af1fa5c6ebfa5)：否則傳送方可能完全停止傳送。
- [太晚送 window update 會明顯影響速度](https://passt.top/passt/commit/?id=28f413d0332c923f1a4a7a05359d90116cbcb4a3)。
- [window 要限制在 send buffer 剩下的空間](https://passt.top/passt/commit/?id=920a479de40b58a81178e5d6e96c0eed30b992d5)：說明裡寫的是非本機的連線。

從目前的程式碼看，同一台主機的連線走另一條路，沒有套用這些處理。

## 測試結果

單位是 Gbit/s。a39d958 版，每種情況測 10 次，每次 3 秒，用的是這個專案自己建的 image（iperf3 3.16），不是 `networkstatic/iperf3`。

`pasta` 不固定 CPU：

- 沒有修改：0.21–0.47
- 只修正原因一：17.4–22.8
- 只修正原因二：0.19–0.63
- 兩個都修正：22.1–22.9

兩個 `pasta` 固定在同一顆 CPU：

- 沒有修改：0.13–0.21
- 只修正原因一：0.06–0.15
- 只修正原因二：0.44–1.05
- 兩個都修正：12.8–13.4

4f22a85 版，不固定 CPU：

- 沒有修改：0.29–0.58（5 次）
- 兩個都修正：20.4–22.9（10 次）

4f22a85 版，改用 `networkstatic/iperf3`，不固定 CPU，各 3 次：

- 沒有修改：0.18–0.45
- 兩個都修正：22.3–22.9

**只修正其中一個，無法解決所有情況：**

- 只修正原因二，在不固定 CPU 時沒有幫助，如上面的數字。
- 讓接收端先停止讀取 8 秒再恢復，傳送 1 GiB。只修正原因一時是 0.21 Gbit/s；只修正原因二，或兩個都修正，約 17 Gbit/s。每種各測 1 次。

## 修改內容

完整修改在 [patches/upstream-proposal.patch](patches/upstream-proposal.patch)，只動到 `tcp.c`：

- **修正原因一**：把「window 是 0 才持續檢查」改成「window 小於一個 MSS 就持續檢查」。
- **修正原因二**：一律依照 send buffer 的剩餘空間計算 window（`tcp_wnd_from_sndbuf()`），拿掉 `LOCAL` 和低延遲連線的特例。

## 已經確認的部分

- 接收端停止 8 秒的情況下，1 GiB 隨機資料仍完整送達。
- 接收端停止時，`pasta` 的 CPU 用量約 1%，和修改前相同。

## 還沒確認的部分

- 沒有執行 passt 自己的測試，也沒有測試 passt 或 vhost-user。
- `LOCAL` 和低延遲連線的特例應該有它的用意。拿掉之後，對低延遲的遠端目的地有多少影響，沒有測量。
- window 小於一個 MSS 時，`tcp_timer_ctl()` 會優先處理 `ACK_TO_TAP_DUE`，再處理 `ACK_FROM_TAP_DUE`，和原本 window 是 0 時一樣。所以送往 container 的重傳可能變慢。
- window 一直很小時，每隔 RTT（封包來回一趟的時間）的一半就會檢查一次。這點和上一點，都沒有在大量連線或雙向同時大量傳輸時測試。
- 連到別台主機時，修改後每秒來回次數少約 2%（15 次的中位數），沒有確認是不是正常波動。

## 可能有關的另一個問題

container 透過 10 Gbit/s 網路連到別台主機時，速度在 0.4–9.9 Gbit/s 之間，而且有重傳；不用 `pasta` 則穩定在 9.9 Gbit/s。這份修改沒有解決它，原因也還沒查。

## 測試腳本與紀錄

https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta
