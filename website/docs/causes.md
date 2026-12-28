---
title: 為什麼會有差距
---

# 為什麼會有差距

主要的原因用對照實驗檢查：只改一個條件，看結果有沒有跟著變。只靠推測、或沒有查清楚的部分會註明。

想自己檢查，可以照[自己動手確認原因](verify.md)一步一步做，只用公開的工具。

## pasta 在同一台主機會卡住

資料的路線是 client → client 的 pasta → server 的 pasta → server。每個 container 各有一個 pasta，負責轉送資料。**問題出在 client 的 pasta，這一節沒有特別說明的 pasta 都是指它。** 經過哪些程式和裝置，以及 TCP 的運作方式，見[TCP 怎麼控制速度](tcp.mdx)。

會用到的 TCP 正式名詞：

- **window**（接收視窗）：接收的一方告訴對方「我現在還願意收多少 bytes」。這裡是 client 的 pasta 告訴 client。
- **window update**：window 變大後，通知對方新的數字。
- **MSS**：一個封包最多能裝多少資料。
- **send buffer**（傳送緩衝區）：資料送出去之前暫放的地方。

window 和 MSS 的定義在 TCP 標準 [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293)。

**瓶頸不是 CPU，是 pasta 沒有正確處理 window。** 傳輸時 pasta 的 CPU 最多只用了約 5%，超過九成的時間沒有資料在傳。

### 什麼時候會發生

server 收資料的速度比 client 送的慢，就可能發生。資料會開始堆積，接著出現兩個問題：

1. **沒有送 window update**：window 縮到小於一個 MSS，之後又變大，pasta 卻沒有通知 client。client 等約 200 毫秒，計時器（persist timer）到了才主動送資料，並從回覆得知新的 window。平常使用時，這是主要原因。
2. **window 超過 send buffer**：pasta 告訴 client 的 window 只看 server 還收得下多少，沒有算自己的 send buffer 放不放得下。放不下的資料被丟掉，很多時候 client 要等 200 到 400 毫秒才會重傳，這段等待叫做 RTO（retransmission timeout）。把 pasta 固定在一顆 CPU 時，這個問題特別嚴重。

停頓一直重複，每次至少約 0.2 秒，所以速度掉到原本的百分之一左右。

### 怎麼確認的

**直接量等待的時間**：超過 20 毫秒沒有送出資料，就算一次停頓。不論 pasta 有沒有固定 CPU，98% 以上的時間都在停頓。

- 不固定 CPU：兩次測試共停頓 45 次，其中 38 次是沒有送 window update。
- 固定在一顆 CPU：兩次測試共停頓 36 次，其中 32 次是 window 超過 send buffer，資料被丟掉，或丟掉之後再次逾時。

**看停頓當下的 window**：例如有一次，client 知道的 window 是 1,408 bytes，小於 MSS 的 61,440 bytes。同一時刻，pasta 自己連線的 window 約 5,370,000 bytes，而且沒有任何資料在路上。

**一次只改一個地方**：修改 pasta 的程式，再比較速度。每種跑 10 次。

不固定 CPU，和平常使用相同：

- 不修改：0.21 到 0.47 Gbit/s
- 只修正 window 超過 send buffer：0.19 到 0.63 Gbit/s
- 只修正沒有送 window update：17 到 23 Gbit/s，偶爾還有重傳
- 兩個都修正：22 到 23 Gbit/s

固定在一顆 CPU：

- 不修改：0.13 到 0.21 Gbit/s
- 只修正 window 超過 send buffer：0.44 到 1.05 Gbit/s
- 只修正沒有送 window update：0.06 到 0.15 Gbit/s
- 兩個都修正：12.8 到 13.4 Gbit/s

不再停頓之後，pasta 的 CPU 才用滿，這時才是 CPU 在限制速度。

**兩個問題都要修**：讓 server 先暫停 8 秒再開始收資料。只修正沒有送 window update 時，恢復後只有 0.2 Gbit/s，要連 window 超過 send buffer 也修正才有 17。但平常傳輸時，只修正後者又沒有用，所以兩個都要修。這項每種只測一次。收到的 1 GiB 資料內容都正確，暫停期間 pasta 的 CPU 都約 1%。

**把路徑拆開來測**：只經過 client 端的 pasta 有 35 到 45 Gbit/s，只經過 server 端的 pasta 約 22。兩段接起來只剩不到 0.6。

**先預測再驗證**：如果原因是「收得比送得慢」，那麼只用一個 pasta，讓 server 變慢，也應該會卡住。結果速度從 33 到 45 掉到 0.16 到 0.33 Gbit/s。同樣是變慢的 server，不經過 pasta 有 25，用修正後的 pasta 有 24。

### 怎麼避開

- **把 container 放在同一個 bridge**：這是最簡單的方法，資料不會經過 pasta。
- **一定要用 pasta 時，讓它走捷徑**：client 啟動時加上 `--network pasta:-T,<連接埠>`，程式改連 `127.0.0.1`。測到的速度是 9 到 66 Gbit/s，每次高低交替，原因沒有查。加上這個選項後，container 也能連到主機在 `127.0.0.1` 上的那個連接埠。
- **沒有用的方法**：把 pasta 的 MTU 改成 1500，速度沒有變快。

這個問題在 pasta 2026_12_04 版和上游 2026-12-23 的程式碼都測得到。上面的修正只用來找原因，沒有經過完整測試，不要直接拿來用。

[執行紀錄一](https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta/evidence/20261228T030811Z)、[執行紀錄二](https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta/evidence/20261228T032011Z)、[修改的內容](https://github.com/braveantony/podman-network-performance-benchmark/tree/main/p10-pasta/patches)

## rootless 一問一答慢 5%

Linux 用 **cgroup** 把程式分組，計算每一組用了多少資源。分組可以一層包一層。每次切換執行的程式，kernel 都要逐層更新統計。

rootless 的 container 在第 6 層，rootful 在第 3 層。一問一答會不停切換程式，所以每一層的成本都會累積。

**怎麼檢查的**：把 rootful 的 container 也放到第 6 層，每次問答要執行的指令數從 62,889 變成 76,674，和 rootless 的 77,060 幾乎相同。

這代表差距主要來自 container 被放在哪一層，和網路本身無關。「逐層更新統計」是依程式執行的熱點推斷的，沒有單獨量。

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p6-rootcause/evidence/20261224T063551Z/70-cgroup-depth.txt)

## host 比 macvlan 慢

host 網路的流量要經過主機的防火牆規則和連線追蹤，約占一問一答一成的 CPU。macvlan 的流量不經過這些規則。

**怎麼檢查的**：讓兩個程式在同一個 container 裡用 `lo` 互連。同樣是 `lo`，但不經過主機的規則，速度就和 macvlan 相同。

主機的防火牆規則越多，這個差距可能越大。

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p6-rootcause/evidence/20261223T175227Z/30-rootless-and-host.txt)

## 小資料在 MTU 1500 的 bridge 特別慢

每次寫入 1 KB 時，系統會把多次寫入合併再送出。MTU 1500 平均每次送 1.1 KB，MTU 9000 平均送 7.9 KB。同樣的資料量，MTU 1500 要處理的次數約是 7 倍。

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p6-rootcause/evidence/20261223T175227Z/50-segments.txt)

## rootless 對外服務比較花 CPU

rootless 對外開放連接埠時，由 `rootlessport` 這個程式接下連線，再把資料複製給 server。rootful 則由 kernel 直接轉送。多一個程式複製資料，就多花 CPU，建立連線時也要多建一條。

封包路徑有[實際觀察](findings.md#rootless-對外開放連接埠時流量不經過-bridge)確認。傳 10 秒資料時，`rootlessport` 用掉 9 秒的 CPU 時間（[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p11-verify/evidence/20261228T074438Z/60-rootlessport.txt)）。

## 還沒查出原因的事

- 每次傳 16 KB 時，host 的速度約是其他網路的 2 倍。
- 第二次開機幾乎每一項都比第一次慢，大多慢 1% 到 8%。
- pasta 反覆建立連線時，偶爾會出現 `Connection reset by peer`。
- client 用 pasta 連到別台主機時，速度忽快忽慢，在 0.4 到 9.9 Gbit/s 之間。不用 pasta 時穩定在 9.9。上面的修正沒有解決這個問題。
