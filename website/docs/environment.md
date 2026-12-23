---
title: 測試環境
---

# 測試環境

測試使用兩台虛擬機。頁面上的主機名稱和 IP 都是範例值，重做時請換成自己環境的值。

## 主機規格

| 項目 | host-a | host-b |
|---|---|---|
| 用途 | 同一台主機的測試；兩台主機測試的 server | 兩台主機測試的 client |
| 作業系統 | Ubuntu 24.04.5 | Ubuntu 24.04.5 |
| Linux kernel | 6.8.0-155 | 6.8.0-136 |
| CPU | 4 vCPU（AMD Ryzen 9 7950X） | 4 vCPU（AMD Ryzen 9 7950X） |
| 記憶體 | 7 GiB | 7 GiB |
| 虛擬化平台 | Proxmox（KVM） | Proxmox（KVM） |
| 對外網卡 | `ens18`，198.18.6.22/16，MTU 9000 | `ens18`，198.18.6.99/16，MTU 9000 |
| macvlan 和 ipvlan 用的網卡 | `ens19`，MTU 9000 | 無 |

## 軟體版本

兩台都先移除 Ubuntu 內建的舊版 Podman，再安裝 GitHub 上的最新版。

| 軟體 | 版本 | 用途 |
|---|---|---|
| Podman | 6.2.1 | 執行 container |
| crun | 1.31 | 實際啟動 container 的程式 |
| conmon | 2.2.1 | 監看 container 的狀態 |
| netavark | 2.1.0 | 建立 bridge、macvlan、ipvlan 網路 |
| aardvark-dns | 2.1.0 | 讓 container 用名稱找到彼此 |
| pasta | 2026_12_04.a39d958 | rootless 的網路轉送 |

安裝步驟在 repo 的 [`host-setup/`](https://github.com/braveantony/podman-network-performance-benchmark/tree/main/host-setup)，每一步都有[執行錄影](https://github.com/braveantony/podman-network-performance-benchmark/tree/main/casts)。

## 測試用的網路

| 名稱 | 類型 | MTU | 建立在 |
|---|---|---|---|
| `pnb-br1500` | bridge | 1500 | rootful 和 rootless |
| `pnb-br9000` | bridge | 9000 | rootful 和 rootless |
| `pnb-macvlan` | macvlan，接在 `ens19` | 9000 | rootful |
| `pnb-ipvlan` | ipvlan L2，接在 `ens19` | 9000 | rootful |
| `pnb-xmacvlan` | macvlan，接在 `ens18` | 9000 | rootful |

`pnb-xmacvlan` 會使用實際網段的 IP。測試前會先掃描預留的範圍，只要有任何機器回應就停止，避免 IP 衝突。

## 測量工具都放在 container 裡

主機上不安裝測量工具。兩個 image 分開，各自負責一件事：

- **bench**：產生網路流量並測量速度和延遲。只建置一次，再複製到兩台主機。rootful、rootless 和兩台主機用的都是同一個 image。
- **observer**：觀察 CPU。裡面的 `perf` 必須和主機的 kernel 版本相同，所以兩台主機各自建置。

## 設定值

- **`ping_group_range = 0 0`**：讓 container 不需要額外權限就能執行 ping。
- **AppArmor 設定檔**：Ubuntu 24.04 預設限制一般帳號建立隔離環境。安裝在 `/usr/local/bin` 的 Podman 需要加上設定檔，才能用 rootless 執行。
