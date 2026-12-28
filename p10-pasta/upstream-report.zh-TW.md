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

先說明一個名詞：window 是接收方告訴傳送方「現在還能再送多少」的額度。這裡由 `pasta` 告訴 container。

### 原因一：額度變大了，卻沒有通知

- `pasta` 只有在額度是 0 時，才會持續檢查額度有沒有變大（保留 `ACK_TO_TAP_DUE`）。
- 額度很小但不是 0（小於一個封包的資料量上限，也就是 MSS），而且資料都已確認收到時，就不會再檢查。
- 之後對方的額度變大，container 卻不知道，只能等自己約 200 毫秒的計時器到期再詢問。

計時器到期時，實際讀到的數值：

- container 知道的額度：1,408 bytes（MSS 是 61,440）
- `pasta` 自己的 socket 可用的額度（`tcpi_snd_wnd`）：5,368,832 bytes，而且沒有等待確認的資料

### 原因二：給的額度超過放得下的量，資料被丟掉

- 連到同一台主機（`LOCAL`）或延遲很低的目的地時，`pasta` 直接把 `tcpi_snd_wnd` 當作額度，沒有看自己的傳送緩衝區還剩多少空間。
- 空間不夠時，`sendmsg()` 只能送出一部分，剩下的被丟掉。
- container 要等重傳計時器到期才會重送：先等 200 毫秒，常常接著再等 400 毫秒。

## 測試結果

單位是 Gbit/s。a39d958 版，每種情況測 10 次，每次 3 秒，用的是這個專案自己建的 image（iperf3 3.16），不是上面的公開 image。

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

4f22a85 版，改用上面的公開 image，不固定 CPU，各 3 次：

- 沒有修改：0.18–0.45
- 兩個都修正：22.3–22.9

**只修正其中一個，無法解決所有情況：**

- 只修正原因二，在不固定 CPU 時沒有幫助，如上面的數字。
- 讓接收端先停止讀取 8 秒再恢復，傳送 1 GiB。只修正原因一時是 0.21 Gbit/s；只修正原因二，或兩個都修正，約 17 Gbit/s。每種各測 1 次。

## 修改內容

完整修改在 [patches/upstream-proposal.patch](patches/upstream-proposal.patch)，只動到 `tcp.c`：

- **修正原因一**：把「額度是 0 才持續檢查」改成「額度小於一個 MSS 就持續檢查」。
- **修正原因二**：一律依照傳送緩衝區的剩餘空間計算額度（`tcp_wnd_from_sndbuf()`），拿掉 `LOCAL` 和低延遲連線的特例。

## 已經確認的部分

- 接收端停止 8 秒的情況下，1 GiB 隨機資料仍完整送達。
- 接收端停止時，`pasta` 的 CPU 用量約 1%，和修改前相同。

## 還沒確認的部分

- 沒有執行 passt 自己的測試，也沒有測試 passt 或 vhost-user。
- `LOCAL` 和低延遲連線的特例應該有它的用意。拿掉之後，對低延遲的遠端目的地有多少影響，沒有測量。
- 額度小於一個 MSS 時，`tcp_timer_ctl()` 會優先處理 `ACK_TO_TAP_DUE`，再處理 `ACK_FROM_TAP_DUE`，和原本額度是 0 時一樣。所以送往 container 的重傳可能變慢。
- 額度一直很小時，每隔 RTT（封包來回一趟的時間）的一半就會檢查一次。這點和上一點，都沒有在大量連線或雙向同時大量傳輸時測試。
- 連到別台主機時，修改後每秒來回次數少約 2%（15 次的中位數），沒有確認是不是正常波動。

## 可能有關的另一個問題

container 透過 10 Gbit/s 網路連到別台主機時，速度在 0.4–9.9 Gbit/s 之間，而且有重傳；不用 `pasta` 則穩定在 9.9 Gbit/s。這份修改沒有解決它，原因也還沒查。

## 測試腳本與紀錄

https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta
