---
slug: /
title: Podman 網路效能測試
---

# Podman 網路效能測試

用 Podman 執行 container 時，可以選擇不同的網路：直接用主機的網路、接在 bridge 上，或是用 pasta、macvlan、ipvlan。選哪一種，會影響 container 傳資料的速度、回應的快慢，以及要花多少 CPU。

這個專案在相同的機器上，用相同的方法測量每一種網路，回答三個問題：

- 每一種網路比直接用主機網路**慢多少**？
- 同一種網路，用一般帳號執行（rootless）和用 root 執行（rootful）**差多少**？
- 差距是**什麼原因**造成的？

例如，下面兩個指令都會啟動一個網頁伺服器，差別只在網路：

```bash
# 1. 使用主機的網路
podman run --rm --network host \
  docker.io/library/busybox httpd -f -p 8080

# 2. 使用 bridge 網路
podman run --rm --network bridge -p 8080:8080 \
  docker.io/library/busybox httpd -f -p 8080
```

第一個直接使用主機的網路。第二個有自己的網路，外面的連線要多經過一層轉發。這個專案測量的就是這一層的代價。

## 結論先看

- **一般用途用 bridge 就好**：速度夠快，也保有網路隔離。
- **同一台主機的 container 不要透過 pasta 互傳大量資料**：其他網路有 15 Gbit/s 以上，pasta 約 0.2 到 0.5，大部分時間都在等待。
- **rootless 在同一台主機只慢一點**：一問一答慢約 5%，大量傳輸看不出明確差別。
- **rootless 對外服務的代價比較大**：用 bridge 加 `-p` 時，建立連線少約 40%，也比較花 CPU。這項只測了一次開機。

完整說明見[結論與建議](conclusions.md)。

## 你想做什麼

- **知道該選哪一種網路** → [結論與建議](conclusions.md)
- **看測量的數字** → [同一台主機](results-local.mdx)、[兩台主機之間](results-cross.mdx)
- **知道為什麼會有差距** → [為什麼會有差距](causes.md)
- **了解各種網路有什麼不同** → [比較哪些網路](networks.mdx)
- **知道設定時要注意什麼** → [設定時會遇到的事](findings.md)
- **判斷這些數字能不能相信** → [怎麼確保數字可信](method.mdx)
- **在自己的機器上重做一次** → [測試環境](environment.md)、[測試項目與工具](tests.md)
- **看測量前的假設對不對** → [假設核對](roadmap.md)

## 先認識幾個名詞

- **container**：把程式和它需要的檔案包在一起執行，和主機上的其他程式隔開。
- **Podman**：執行 container 的工具。
- **rootful**：用 root 身分執行 Podman，可以直接設定主機的網路。
- **rootless**：用一般帳號執行 Podman，比較安全，但不能直接設定主機的網路，部分網路需要額外的程式幫忙轉送。
- **頻寬**：每秒能傳多少資料，單位是 Gbit/s，越高越好。
- **延遲**：送出請求到收到回應要多久，單位是微秒（µs，百萬分之一秒），越低越好。
