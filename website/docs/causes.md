---
title: 為什麼會有差距
---

# 為什麼會有差距

主要的原因用對照實驗檢查：只改一個條件，看結果有沒有跟著變。只靠推測、或沒有查清楚的部分會註明。

## pasta 在同一台主機會卡住

資料的路線是 client → pasta → server。pasta 是中間負責轉送的程式。

1. pasta 會告訴 client 還可以送多少。它只看 server 還收得下多少，沒有算自己送往 server 的緩衝區。
2. client 照著送，pasta 的緩衝區先滿了，放不進去的資料被丟掉。
3. client 沒收到回應，要等一段時間才會重傳。10 秒內量到 16 次送不完，client 重傳了 502 次。

**怎麼檢查的**：只加大 pasta 送往 server 的緩衝區，資料送不完的次數從 16 降到 1，速度從 0.16 升到 1.30 Gbit/s。

**還不確定的**：

- 加大之後仍然不快，剩下的原因沒有查。緩衝區是重要原因之一，不是全部。
- 第 1 步和第 2 步的「丟掉」是看 pasta 的原始碼判斷的，沒有直接觀察到。
- 縮小 client 的緩衝區，速度也升到 0.76 Gbit/s，但送不完的次數反而變多。可見送不完的次數不能單獨解釋速度。
- 每種設定只追蹤了一次，也沒有修改 pasta 的程式重測。

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p6-rootcause/evidence/20261223T175227Z/10-pasta-stall.txt)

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

封包路徑有[實際觀察](findings.md#rootless-對外開放連接埠時流量不經過-bridge)確認。成本來自複製資料這一點是依路徑推測，沒有另外做對照實驗。

## 還沒查出原因的事

- 每次傳 16 KB 時，host 的速度約是其他網路的 2 倍。
- 第二次開機幾乎每一項都比第一次慢，大多慢 1% 到 8%。
- pasta 反覆建立連線時，偶爾會出現 `Connection reset by peer`。
