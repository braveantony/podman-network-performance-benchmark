# Podman 網路效能基準測試計劃

## 1. 目標

1. 量測各種 Podman network 上 container 之間的**頻寬**（throughput）與**延遲**（latency）。
2. 在同一種 network 上，比較 **rootful** 與 **rootless** 的差距。
3. 以 **host network** 為基準，所有結果都換算成「相對 host 的百分比」。
4. 除了數字，也記錄每種情境的 **CPU 成本**，用來解釋差異（例如 pasta 是 user-space 轉發）。

## 2. 測試環境（2026-12-15 實測）

| 項目 | 值 |
|---|---|
| OS | Ubuntu 24.04.5 LTS，KVM 虛擬機 |
| CPU / RAM | 4 vCPU / 7 GiB |
| Podman 版本 | 兩台都是 **podman 6.2.1**、**crun 1.31**、**conmon 2.2.1**（2026-12-16 從 GitHub 最新 release 原始碼編譯），**netavark 和 aardvark-dns 2.1.0**（GitHub release 官方執行檔，已驗 sha256），pasta 2026_12_04.a39d958（passt.top 上游原始碼編譯）。Ubuntu 的舊套件（podman、crun、conmon、netavark、aardvark-dns、passt）已經全部 purge，新版一律放在 `/usr/local` |
| Rootless 網路 | `pasta`（/usr/local/bin/pasta）；Podman 6 已移除 slirp4netns |
| NIC | `ens18` 198.18.6.22/16（預設路由）、`ens19` 198.19.1.31/24、`tailscale0` |
| 第二台主機 | `host-b`（198.18.6.99/16，只有 `ens18` 一張網卡）：Ubuntu 24.04.5、4 vCPU / 7 GiB、KVM、kernel 6.8.0-136（本機是 6.8.0-155）、sudo 可用。Podman 堆疊直接複製 .22 編好的執行檔，並加上 `/etc/apparmor.d/usr.local.bin.podman`，否則 rootless 會失敗 |
| CPU governor | 沒有 cpufreq（VM），無法調整 |
| sudo | 可用（rootful 測試需要） |
| 主機上的量測工具 | 都沒安裝，一律放進測試 image |

> VM 的 CPU 會被 hypervisor 上的其他負載影響，所以每項測試都要重複多次，並且報告變異量。

## 3. 測試矩陣

### 3.1 網路情境

| ID | 網路 | rootful | rootless | container 之間的流量路徑 |
|---|---|---|---|---|
| `host` | `--network host` | ✔（**基準**） | ✔ | host loopback |
| `bridge` | 自建 netavark bridge（`bench-br`） | ✔ | ✔ | veth → bridge → veth（rootless 在 rootless-netns 裡） |
| `pasta` | `--network pasta` | ✘ 不支援 | ✔ | client ns → pasta → host socket → pasta → server ns |
| `macvlan` | macvlan，parent `ens19` | ✔ | ✘ 不支援 | macvlan 子介面之間 |
| `ipvlan` | ipvlan L2，parent `ens19` | ✔ | ✘ 不支援 | ipvlan 子介面之間 |
| `bridge-j` | 自建 bridge，`--opt mtu=9000` | ✔ | ✔ | 同 `bridge`，只改 MTU |

說明：

- **基準**是 rootful `host`。所有量測工具一律在 podman container 裡執行，主機上不安裝量測工具。
- `macvlan` 和 `ipvlan` 只有 rootful 可用；`pasta` 只有 rootless 可用（Podman 6.2.1 rootful 會回報 `pasta networking is only supported for rootless mode`，2026-12-16 實測）。這三種都不能拿來做 rootful 與 rootless 的比較。
- macvlan 的 host 無法和自己的子介面通訊，所以兩端都必須是 container。parent 選 `ens19`，避免影響管理用的 `ens18`。
- 在 `pasta` 情境裡，server 用 `-p` 發布 port，client 連 host IP，這是 pasta container 互連的實際路徑。
- 每個情境都記錄 **MTU**。pasta 預設 MTU 是 65520，bridge 是 1500，這會大幅影響 TCP 頻寬，報告裡要另外標註。`bridge-j`（MTU 9000）就是用來分開「MTU 的影響」和「網路類型的影響」。

### 3.2 跨主機情境（server 在 .22，client 在 .99）

流量會實際經過 `ens18` 和 Proxmox bridge。基準是兩台主機都用 `host` network。

| ID | rootful | rootless | 做法 |
|---|---|---|---|
| `x-host` | ✔（**跨主機基準**） | ✔ | server 用 `--network host` |
| `x-bridge` | ✔ | ✔ | server 在 bridge 上並 `-p` 發布 port；rootful 走 netavark DNAT，rootless 走 pasta 的 port forwarding |
| `x-pasta` | ✘ | ✔ | server 用 `--network pasta -p` |
| `x-macvlan` | ✔ | ✘ | parent 用 `ens18`（兩台主機只有這個網段互通），`--subnet 198.18.0.0/16 --gateway 198.18.0.254 --ip-range 198.18.6.128/26` |

client 端固定用 .99 上的 rootful `--network host` container，這樣差異只來自 server 端的網路類型。兩台使用同一個 image digest（用 `podman save` 和 `podman load` 複製到 .99）。

跨主機只跑 TCP 單流、TCP 反向、TCP_RR 和 ping，控制總時間。

### 3.3 量測項目

| 類別 | 工具 | 參數 | 指標 |
|---|---|---|---|
| TCP 頻寬，單流 | iperf3 | `-t 30 -O 3 -J` | Gbit/s，retransmits |
| TCP 頻寬，反向 | iperf3 | `-R` | Gbit/s |
| TCP 頻寬，多流 | iperf3 | `-P 4` | Gbit/s |
| UDP 頻寬與丟包 | iperf3 | `-u -b {1G,5G,max} -l 1400` | Gbit/s、loss %、jitter |
| TCP 請求／回應延遲 | netperf | `TCP_RR -o P50_LATENCY,P90_LATENCY,P99_LATENCY,MEAN_LATENCY` | µs |
| UDP 請求／回應延遲 | netperf | `UDP_RR`（欄位同上） | µs |
| 連線建立成本 | netperf | `TCP_CRR` | 每秒交易數 |
| ICMP RTT | ping | `-c 1000 -i 0.01` | min/avg/max/mdev |
| CPU 成本 | `pidstat` / `/proc/stat` | 測試期間取樣 | 每 Gbit 用掉的 CPU%，pasta 行程的 CPU |

## 4. 方法論（控制變因）

1. **同一個 image**：rootful 和 rootless 用同一個 image digest，用 `podman image scp` 或 `podman save | sudo podman load` 複製。
2. **CPU pinning**：server 用 `--cpuset-cpus=1`，client 用 `--cpuset-cpus=2`，CPU 0 留給系統和 pasta。`host` 情境一樣用 `--cpuset-cpus`。
3. **資源限制一致**：不設 memory 和 cpu quota，避免 cgroup throttling 干擾。
4. **重複次數**：每組測 5 次（pilot 先測 3 次），每次 30 秒，前 3 秒 warm-up 不計（`-O 3`）。
5. **順序隨機化**：每輪打亂情境順序，避免時間漂移的系統性偏差。
6. **冷卻時間**：兩組測試之間間隔 5 秒。
7. **環境快照**：每輪開始前記錄 `podman info`、`uname -r`、pasta 版本、`ip -d link`、MTU、loadavg，寫入 `results/<run-id>/env.json`。
8. **乾淨狀態**：每組測完就刪掉 container；network 每輪開始前重建。
9. **統計**：報告 median、p25 / p75 與變異係數（CV）。CV > 10% 的數據要標記並重測。

## 5. Repo 結構

```
.
├── PLAN.md
├── README.md                  # 使用方式與結論摘要
├── image/
│   └── Containerfile          # iperf3、netperf、sockperf、iputils、sysstat（版本鎖定）
├── config/
│   └── matrix.yaml            # 情境 × 測項 × 重複次數，單一事實來源
├── scripts/
│   ├── 00-preflight.sh        # 檢查 podman、sudo、NIC、版本，寫入 env.json
│   ├── 10-build-image.sh      # build image 並複製到 rootful 的 storage
│   ├── 20-networks.sh         # create / destroy 各情境的 network（idempotent）
│   ├── 30-run-case.sh         # 跑一個（情境 × 測項 × 第 N 次），輸出原始 JSON
│   ├── 40-run-matrix.sh       # 依 matrix.yaml 隨機排序並逐一呼叫 30
│   └── 90-cleanup.sh
├── analysis/
│   ├── parse.py               # 原始 iperf3 / netperf / ping 輸出 → results.csv
│   └── report.py              # 統計、相對 host 的 %、圖表
└── results/
    └── <run-id>/              # raw/、env.json、results.csv、charts/
```

`30-run-case.sh` 的介面：`--scenario bridge --mode rootless --test tcp_rr --rep 3`。rootful 一律在內部加 `sudo podman`，不要寫兩套腳本。

## 6. 執行階段

| 階段 | 工作 | 完成條件 |
|---|---|---|
| P0 前置 | 寫 preflight，安裝 sysstat；確認 `ens19` 可以當 macvlan parent | `env.json` 產生成功 |
| P1 Image | Containerfile、build、複製到 rootful | `podman images` 和 `sudo podman images` 的 digest 相同 |
| P2 Networks | `20-networks.sh up/down`，涵蓋所有情境 | 每個情境的 client 都 ping 得到 server |
| P3 Runner | `30-run-case.sh`，單一情境可以跑出 JSON | `host` 情境的 iperf3 JSON 解析成功 |
| P4 Pilot | 全矩陣，每組 3 次、每次 10 秒 | 全部成功，看 CV 決定正式的重複次數 |
| P5 正式 | 單機全矩陣，每組 5 次、每次 30 秒（約 4.5 小時，可以放背景跑） | `results.csv` 沒有缺項 |
| P5b 跨主機 | 見 3.2 節，client 放在 .99 | 跨主機的 `results.csv` 沒有缺項 |
| P6 分析 | parse 和 report，產生圖表 | 見第 7 節 |
| P7 報告 | README 寫結論、限制與重現步驟 | 別人照 README 可以重跑 |

時間估算：單機有 9 個情境組合，約 4.5 小時；跨主機有 6 個組合，只測 TCP 單流、反向、TCP_RR 和 ping，約 1 小時。如果太久，UDP 只保留 `max` 一種速率，或把 TCP_CRR 降為選配。

## 7. 產出

1. **頻寬長條圖**：每個情境的 TCP 單流、多流和反向，rootful 和 rootless 並排，畫一條 host = 100% 的參考線。
2. **延遲圖**：TCP_RR 的 P50 和 P99，用 box 或點圖呈現。
3. **rootful vs rootless 差距表**：只列兩種模式都有的情境（host、bridge、bridge-j、x-host、x-bridge）。
4. **CPU 成本表**：每 Gbit/s 用掉的 CPU%。
5. **結論**：用一段話回答三個問題：哪種 network 最接近 host、rootless 的代價有多大、代價來自哪裡。

## 8. 預期假設（測完再驗證）

- H1：`host` 的 rootful 和 rootless 沒有顯著差異，兩者都在同一個 network namespace。
- H2：`bridge` 的 container 互連流量都在 kernel 內，rootful 和 rootless 應該差不多，大約是 host 的 80–95%。
- H3：`pasta` 經過 user-space 轉發，延遲會明顯較高，CPU 成本也最高。但高 MTU 可能讓單流頻寬不差。
- H4：`macvlan` 和 `ipvlan` 的延遲最接近 host。
- H5：rootless 的主要代價出現在「經過 pasta 的路徑」，而不是 rootless 本身。

## 9. 風險與限制

- **VM 雜訊**：hypervisor 搶 CPU 會讓數據不穩定，用重複測量和 CV 門檻處理。
- **單機與跨主機的意義不同**：單機測的是 namespace 和轉發的開銷；跨主機的瓶頸可能是 VM 的 virtio NIC 或 Proxmox bridge，所以跨主機只和跨主機的 `host` 基準比較。
- **跨主機 macvlan 會占用 172.20 網段的 IP**：使用者指定 `198.18.6.128/25`。2026-12-16 掃描時只有 `198.18.6.254` 有回應，所以 `--ip-range` 用 `198.18.6.128/26`（.128–.191），避開 .254。
- **只有 4 vCPU**：`-P 4` 和 pasta 會搶 CPU，報告時要說明。
- **ping 權限**：rootless container 預設不能 ping。兩台的 `/etc/containers/containers.conf` 都加了 `default_sysctls = ["net.ipv4.ping_group_range=0 0"]`。
- **tailscale0**：不使用，但可能影響 nftables 規則，preflight 時要記錄防火牆狀態。

## 10. 待決事項

- [x] 加入跨主機測試：第二台主機是 198.18.6.99
- [x] 單機的 macvlan 和 ipvlan 用 `ens19` 當 parent
- [x] 加入 MTU 9000 的 bridge 對照組（`bridge-j`）
- [x] 預設分支改為 `main`
- [x] 打通到 198.18.6.99 的 SSH key 登入，並確認環境
- [x] 跨主機 macvlan 使用 198.18.6.128/25 裡的 `198.18.6.128/26`
- [x] 兩台都升級到 GitHub 最新的 Podman 6.2.1
- [x] 一律使用 podman container 執行量測工具，主機上不安裝
