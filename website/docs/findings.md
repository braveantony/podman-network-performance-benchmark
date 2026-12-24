---
title: 設定時會遇到的事
---

# 設定時會遇到的事

這些是準備測試環境時，在測試機上實際遇到並確認過的事。使用的是 Podman 6.2.1；其他版本可能不同。

哪種網路比較快，見[結論與建議](conclusions.md)。

## bridge 的預設 MTU，rootful 和 rootless 不一樣

建立 bridge 網路時沒有指定 MTU，rootful 和 rootless 會拿到不同的值，而且都不是常見的 1500：

```output
預設 MTU：rootful=9000 rootless=65520
```

rootful 的值和主機對外網卡的 MTU 相同，都是 9000。rootless 的 bridge 在另一個 netns 裡（netns 是一組獨立的網卡和 IP），那裡的對外網卡由 pasta 建立，MTU 是 65520。

MTU 會直接影響速度，用預設值比較 rootful 和 rootless，等於同時改了兩個條件。

**怎麼處理**：建立網路時明確指定 MTU。

```bash
podman network create -d bridge -o mtu=1500 my-network
```

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p2-networks/evidence/20261223T034451Z/05-default-bridge-mtu.txt)

## rootless 對外開放連接埠時，流量不經過 bridge

server 接在 bridge 上，並用 `-p` 對外開放連接埠。從另一台主機連進來，觀察 server container 裡的兩張網卡各收到多少資料：

```output
rootful server container 收到：lo=0 MB  eth0=3527 MB
rootless server container 收到：lo=3711 MB  eth0=0 MB
```

- **rootful**：資料全部從 `eth0` 進來，也就是經過 bridge。
- **rootless**：資料全部走 container 自己的 `lo`，bridge 完全沒有用到。

原因是 rootless 由 `rootlessport` 這個程式接下連線，再直接在 container 的 netns 裡連到 server。詳細路徑見[比較哪些網路](networks.mdx#rootless-的-bridge)。

這代表：

- rootless 對外服務時，調整 bridge 的 MTU 不會有效果。
- 跨主機比較 rootful 和 rootless 的 bridge，比的其實是兩種轉送方式：kernel 的 DNAT，和 `rootlessport` 複製資料。
- 同一台主機上的兩個 container 透過 bridge 互連時，rootful 和 rootless 都會經過 bridge，不受這個現象影響。

[執行紀錄](https://github.com/braveantony/podman-network-performance-benchmark/blob/main/p2-networks/evidence/20261223T041932Z/40-published-port-path.txt)

## rootless 的 macvlan 看起來能啟動，但外面連不到

rootless 建立 macvlan 時，如果指定的網卡和主機的對外網卡同名，container 可以正常啟動，也會拿到 IP，但其他主機連不到它：

```output
x-macvlan   rootless  不支援：能啟動，但 client 連不到 198.18.6.129
```

原因是 rootless 有自己獨立的 netns。裡面也有一張叫 `ens18` 的網卡，但那是 pasta 建立的虛擬網卡，不是主機的實體網卡。container 接到的是這張虛擬網卡。

指定其他網卡時，會直接啟動失敗：

```output
macvlan     rootless  不支援：啟動失敗，Error: netavark: Netlink error: No such device (os error 19)
```

**怎麼處理**：需要 macvlan 或 ipvlan 時，使用 rootful。

## pasta 網路只能在 rootless 使用

rootful 指定 `--network pasta` 會直接失敗：

```output
Error: invalid config provided: pasta networking is only supported for rootless mode or when inside a nested userns
```

## rootless 不能用 Podman 的參數固定 CPU

在這兩台主機上，rootless 使用 `--cpuset-cpus` 會啟動失敗，因為系統沒有把這項控制權交給一般帳號。

**怎麼處理**：改在 container 裡用 `taskset` 指定 CPU。

```bash
podman run --rm docker.io/library/busybox taskset 4 nproc
```

`taskset` 後面的數字是 CPU 的代碼，`4` 代表 CPU 2。這個指令會印出 `1`，表示程式只能使用 1 顆 CPU。

## 轉送程式放在哪顆 CPU，會明顯影響 pasta 的速度

兩個 container 都在同一台主機、都使用 pasta 時，把兩個 pasta 都固定在 CPU 0，速度會比讓系統自己安排慢很多。這是初步測試，每種各跑 6 次，每次 3 秒：

- 由系統安排：0.26 到 0.59 Gbit/s
- 都固定在 CPU 0：0.13 到 0.15 Gbit/s

兩種情況的速度都很低，原因見[為什麼會有差距](causes.md#pasta-在同一台主機會卡住)。

## UDP 掉包發生在接收端，不是網路上

以每秒 1 Gbit 傳送 UDP 時，連直接使用主機網路也會掉包，初步測試約 8%。kernel 的計數器顯示，掉的封包幾乎全部都已經送到 server，只是 server 來不及讀取，接收用的暫存空間滿了。

所以看到 UDP 掉包時，不能直接認定是網路的問題。測試也因此加入了更低的速率。

## 測試工具遇到的問題

重做這個測試時，可能會遇到同樣的狀況：

- **ping 顯示 `Operation not permitted`**：Podman 預設不給 container 傳送原始封包的權限。測試用的 image 改用不需要特殊權限的方式。
- **Ubuntu 24.04 內建的 Flent 無法執行**：它需要的 `distutils` 已經從 Python 3.12 移除，改用 PyPI 上的 2.3.0 版。
- **Flent 測不到 UDP 延遲**：經過連接埠轉發時，用 netperf 測 UDP 會失敗。在 server 端同時執行 irtt，Flent 就會改用它。
- **sockperf 的 CPU 使用率是 0%**：sockperf 開始前有 2 秒暖機，觀察 CPU 的時間要跟著延長，否則會量到閒置的時候。
