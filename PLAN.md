# Podman 網路效能基準測試計劃（專家版）

> 方法論參考 Cilium 的 CNI Performance Benchmark 與 `cilium connectivity perf`（資料來源：DeepWiki cilium/cilium），以及 active benchmarking 和 Flent/bufferbloat 社群的量測慣例。

## 1. 要回答的問題

1. 各種 Podman network 上，container 之間的**頻寬**、**請求／回應速率**、**連線建立速率**和**延遲分佈**，與 host network 相比差多少？
2. 在同一種 network 上，**rootful 和 rootless** 差多少？差在哪裡？
3. 每個差異的**原因**是什麼（瓶頸在哪一顆 CPU、哪個行程、哪段 kernel 路徑）？
4. **滿載時**延遲會惡化多少？
5. 每處理 1 Gbit/s 或每筆交易，要花多少 **CPU**？

原則：**每個數字都要附上它的瓶頸**。只有數字、沒有原因的結果不放進結論。

## 2. 測試環境

| 項目 | host-a（198.18.6.22） | host-b（198.18.6.99） |
|---|---|---|
| 角色 | 單機測試的 client 與 server；跨主機測試的 server | 跨主機測試的 client |
| OS／kernel | Ubuntu 24.04.5／6.8.0-155 | Ubuntu 24.04.5／6.8.0-136 |
| CPU／RAM | 4 vCPU／7 GiB（KVM on Proxmox） | 4 vCPU／7 GiB（KVM on Proxmox） |
| NIC | `ens18` 198.18.6.22/16、`ens19` 198.19.1.31/24、`tailscale0` | `ens18` 198.18.6.99/16 |
| Podman 堆疊 | podman 6.2.1、crun 1.31、conmon 2.2.1、netavark／aardvark-dns 2.1.0、pasta 2026_12_04.a39d958 | 同左 |

- Podman 堆疊由 `host-setup/` 腳本安裝，過程錄在 `casts/`。
- Ubuntu 的 Podman 相關套件已全部 purge，新版都在 `/usr/local`。
- `containers.conf` 設定了 `ping_group_range=0 0`，讓 rootless container 不需 NET_RAW 也能 ping。
- 規則：**所有量測工具都在 podman container 裡執行**，主機上不安裝量測工具。
- 兩台的實體網卡 MTU 都是 **9000**（2026-12-18 由 P0 的 env.json 確認），每個 NIC 只有 1 組 queue。

## 3. 測試矩陣

### 3.1 單機情境（client 和 server 都在 host-a）

| ID | 網路 | rootful | rootless | 流量路徑 |
|---|---|---|---|---|
| `host` | `--network host` | ✔ **基準** | ✔ | host loopback |
| `bridge` | netavark bridge，`-o mtu=1500` | ✔ | ✔ | veth → bridge → veth（rootless 在 rootless-netns 裡） |
| `bridge-j` | netavark bridge，`-o mtu=9000` | ✔ | ✔ | 同上，只改 MTU |
| `pasta` | `--network pasta`，server 用 `-p` 發布 port | ✘ 不支援 | ✔ | client ns → pasta → host socket → pasta → server ns |
| `macvlan` | parent `ens19` | ✔ | ✘ 不支援 | macvlan 子介面之間 |
| `ipvlan` | L2，parent `ens19` | ✔ | ✘ 不支援 | ipvlan 子介面之間 |

- **基準**：Cilium 用「拿掉 Kubernetes 的 host-to-host」當上限。我們依規則一律用 container，所以基準是 rootful `--network host` container。它和主機共用 network namespace，網路路徑相同。
- 能比較 rootful 和 rootless 的情境只有 `host`、`bridge`、`bridge-j`。`pasta` 只有 rootless（Podman 6.2.1 實測）；`macvlan` 和 `ipvlan` 只有 rootful。

### 3.2 跨主機情境（server 在 host-a，client 在 host-b）

| ID | rootful | rootless | 做法 |
|---|---|---|---|
| `x-host` | ✔ **跨主機基準** | ✔ | server 用 `--network host` |
| `x-bridge` | ✔ | ✔ | server 在 bridge 上並 `-p` 發布 port（rootful 走 netavark DNAT，rootless 由 `rootlessport` 在主機上接收，再從 container 自己的 `lo` 連到 server，不經過 bridge） |
| `x-pasta` | ✘ | ✔ | server 用 `--network pasta -p` |
| `x-bridge-j` | ✔ | 不測 | 同 `x-bridge`，bridge 的 MTU 改成 9000。rootless 不經過 bridge，和 `x-bridge` 是同一條路徑 |
| `x-macvlan` | ✔ | ✘ | parent `ens18`，`--subnet 198.18.0.0/16 --gateway 198.18.0.254 --ip-range 198.18.6.128/26` |

- client 固定用 host-b 上的 rootful `--network host` container，所以差異只來自 server 端。
- macvlan 的 IP：使用者指定 `198.18.6.128/25`。2026-12-16 掃描時只有 `.254` 有回應，所以限定在 `.128/26`（.128–.191）。

### 3.3 測項（借用 Cilium 的三大類，再補上延遲）

| 類別 | 工具與模式 | 參數掃描 | 主要指標 |
|---|---|---|---|
| 頻寬 | netperf `TCP_STREAM`；多條連線同時啟動多個 netperf，各自指定資料 port | 連線數 1、2、4；訊息大小 64 B、1 KB、16 KB、64 KB | Gbit/s；每 Gbit/s 的 CPU 成本 |
| 請求／回應 | netperf `TCP_RR`（持續連線） | 請求／回應大小 1 B、1 KB、16 KB；並行 1、4 | 每秒交易數；P50／P90／P99 延遲（netperf 不提供 P99.9，由 sockperf 補） |
| 連線建立 | netperf `TCP_CRR`（每筆交易一條新連線） | 並行 1、4 | 每秒連線數 |
| UDP | netperf `UDP_RR`；iperf3 `-u` 固定速率 | 速率 0.2、0.5、1、3 Gbit/s，以及不限速（試跑時 `x-host` 在 1 Gbit/s 就會掉包） | 延遲；丟包率；jitter |
| 固定速率延遲（開放式迴圈） | sockperf `under-load --mps` | 1 萬、5 萬、10 萬 msg/s | 延遲分佈，避免 coordinated omission |
| 滿載延遲 | Flent `rrul`（4 上 4 下 TCP 加 irtt 的 UDP 延遲；去掉 ICMP） | — | 滿載時延遲上升多少 |
| 固定負載的 CPU 成本 | iperf3 `--fq-rate` 限速在相同 Gbit/s | 1、3 Gbit/s | 所有情境在**相同負載**下的 CPU%（參考 Cilium 把 CPU 正規化到固定頻寬） |
| 交叉驗證 | iperf3 `TCP` 對照 netperf `TCP_STREAM` | 只用預設大小 | 兩種工具應該在 10% 以內 |

## 4. 工具清單

### 4.1 產生負載與量測

| 工具 | 用途 | 為什麼選它 |
|---|---|---|
| **netperf**（`netserver` 加上 netperf） | `TCP_STREAM`、`TCP_RR`、`TCP_CRR`、`UDP_RR`；用 `-o` 輸出 P50／P90／P99 | Cilium 的報告和 `cilium connectivity perf` 都用它，結果可以直接對照 |
| **super_netperf** | 同時啟動 N 個 netperf，把結果加總 | Cilium 的報告用它做 32 條並行；我們只有 4 vCPU，所以最多 4 條 |
| **iperf3** | 交叉驗證 TCP 頻寬；UDP 丟包和 jitter；固定速率負載（TCP 用 `--fq-rate`，UDP 用 `-b`） | 通用、輸出 JSON，UDP 統計比 netperf 完整 |
| **sockperf** | 固定速率的開放式延遲測試（`under-load --mps`） | 避免 RR 類測試在系統變慢時低估尾端延遲 |
| **Flent** 加 **irtt** | `rrul` 滿載延遲；每個測項的時間序列圖、box plot、延遲 CDF | 業界量測 bufferbloat 和滿載延遲的標準工具，內建多組結果比較圖 |
| **ping** | ICMP RTT 健全性檢查 | 簡單基準 |

### 4.2 觀察瓶頸（active benchmarking）

| 工具 | 看什麼 |
|---|---|
| **mpstat** `-P ALL 1` | 每顆 CPU 的 %usr、%sys、%soft、**%steal**（被 hypervisor 搶走的時間） |
| **pidstat** `-u -w 1` | pasta、netserver、netperf 等行程的 CPU 和 context switch |
| **perf stat** | cycles、instructions，換算成**每 byte 或每筆交易用掉多少 cycles** |
| **perf record** 加 **FlameGraph** | 異常情境的熱點函式（kernel 和 user space，例如 pasta） |
| **bpftrace** | softirq 延遲分佈、TCP 重傳、封包丟棄的位置 |
| **nstat** | TCP 重傳、丟包等計數器在測試前後的差值 |
| **ethtool** `-k`／`-S`、`/proc/interrupts` | offload 設定（GSO、GRO、TSO）、網卡統計、中斷落在哪顆 CPU |

觀察工具放在獨立的 observer container 裡執行（`--privileged --pid=host --network=host`）。perf 必須和主機 kernel 版本相符，所以兩台各自 build 對應版本的 `linux-tools`。

### 4.3 分析與報告

| 工具 | 用途 |
|---|---|
| **Python**：pandas、SciPy、matplotlib | 解析原始資料；bootstrap 95% 信賴區間、Mann-Whitney U 檢定、Holm 校正；畫總結圖（相對 host 的 %、rootful 和 rootless 的差距、CPU 成本） |
| **Flent** 繪圖 | 每個測項的時間序列、box plot、CDF，輸出 SVG |
| **FlameGraph** | 產生互動式 SVG 火焰圖 |
| **Docusaurus** | 最終報告網站（GitHub Pages），嵌入圖表、火焰圖和 asciinema 錄影 |

## 5. 環境控制（參考 Cilium tuning guide，並依 VM 環境調整）

| 項目 | 做法 | 備註 |
|---|---|---|
| CPU governor、C-states | VM 裡沒有 cpufreq，無法調整 | 在報告中說明 |
| **Proxmox vCPU pinning** | 兩台 VM 的 vCPU 固定在不同實體核心上，測試期間不跑其他重負載 VM | **需要使用者在 Proxmox 上設定** |
| irqbalance | 測試期間停用，virtio-net 中斷固定在 CPU 0 | 參考 Cilium tuning guide |
| CPU 配置 | CPU 0：系統、中斷、rootless 的轉送程式（pasta、rootlessport；P4 比較後定案）；CPU 1：server；CPU 2：client（sockperf 用 CPU 2、3）；CPU 3：observer | 在 container 裡用 `taskset` 固定。rootless 沒有 cpuset controller，不能用 `--cpuset-cpus`，所以兩種模式都用 `taskset` |
| offload | 記錄 `ethtool -k`，不做修改 | 每輪寫進 `env.json` |
| MTU | bridge 一定明確指定，每個情境都記錄 | Podman 6.2.1 的 bridge 預設不是 1500：這台 rootful 是 9000，rootless 是 65520。pasta 預設 65520 |
| 防火牆 | 記錄 `nft list ruleset` | tailscale 會加入規則 |
| 雜訊監控 | 每次測試都記錄 `%steal` | `%steal` 平均超過 2% 的那次作廢重測 |

## 6. 統計方法

1. **雜訊底線（A/A 測試）**：`host` 對 `host` 連續跑 10 次，量出同一情境的自然變異。差異小於這個底線的，一律報告「沒有顯著差異」。
2. **重複與順序**：每組至少 5 次，正式測量 10 次；每輪打亂情境順序，避免時間漂移造成偏差。
3. **跨開機變異**：正式測量分兩次開機（兩個 session）執行，比較兩次的結果，確認 VM 配置不同不會改變結論。
4. **報告方式**：中位數加 bootstrap 95% 信賴區間；延遲看分佈（P50、P90、P99、P99.9），不看平均。
5. **比較方式**：Mann-Whitney U 檢定加 Holm 多重比較校正，並報告差異大小（相對差 % 和 Cliff's delta）。
6. **暖機**：每次測試前 3 秒不計（iperf3 `-O 3`，netperf 先跑一次短測試）。

## 7. 執行階段

| 階段 | 工作 | 完成條件 |
|---|---|---|
| P0 環境控制 | preflight 腳本：記錄環境、停用 irqbalance、固定中斷；請使用者設定 Proxmox pinning | 兩台都產生 `env.json` |
| P1 Image | bench image（netperf、iperf3、sockperf、flent、irtt）和 observer image（sysstat、perf、bpftrace、FlameGraph） | rootful 和 rootless 的 image digest 相同；host-b 上的 digest 也相同 |
| P2 Networks | `bench/networks.sh up/down`，涵蓋所有情境 | 每個情境的 client 都能連到 server |
| P3 Runner | `run-case.sh`：一次跑一組（情境、模式、測項、參數、第幾次），同時啟動 observer | 原始輸出和觀察資料都存進 `results-raw/<run-id>/raw/`（不進 git），公開的是 `results/<run-id>/summary.csv` |
| P4 工具驗證 | A/A 雜訊測試；netperf 對照 iperf3；`host` 基準的 CPU 天花板 | 雜訊底線確定；兩種工具差距在 10% 以內 |
| P5 粗掃 | 所有情境、所有測項，3 次、每次 10 秒 | 找出明顯的差異和異常，列成清單 |
| P6 深入分析 | 對異常項目做 perf、FlameGraph、bpftrace | 每個異常都寫下瓶頸說明 |
| P7 正式測量 | 9 種情境和模式，每組共 10 次、每次 30 秒，分兩次開機各 5 次。測大、中、小訊息的頻寬、往返延遲、建立連線、固定 3 Gbit/s 的成本、UDP 延遲和滿載延遲。經過轉送程式的情境加測「不限制 CPU」 | 信賴區間夠窄，可以下結論 |
| P8 跨主機 | 3.2 節的情境，流程同 P5–P7 | 跨主機結果完整 |
| P9 分析與報告 | 統計、圖表、結論 | 第 8 節的產出都完成 |
| P10 文件網站 | 用 `astack:writing-documentation` 的規範搭配 Docusaurus，發布到 GitHub Pages。網站在 `website/` | 網站上線 |

**進度**
- P0 完成（2026-12-18）：`host-setup/40-preflight.sh` 把 virtio 網卡中斷固定到 CPU 0（重開機後要重跑），取樣 `%steal`，產生 `results/env/<host>/env-*.json`。兩台都合格，`%steal` 為 0。
- P1 完成（2026-12-18）：`host-setup/50-build-images.sh`。`localhost/pnb-bench:3` 在兩台、rootful 和 rootless 的 image ID 都是 `500254d4b1d5…`；observer 依 kernel 各自 build（`pnb-observer:3-<kernel>`）。
  - netperf 從原始碼編譯（`--enable-demo --enable-histogram --enable-burst`），P50／P99 延遲有值。
  - Ubuntu 的 flent 2.1.1 在 Python 3.12 無法執行，改用 PyPI 的 flent 2.3.0。
  - Podman 預設不給 NET_RAW，所以拿掉 ping 的檔案 capability，改用 ICMP datagram socket；fping 5.1 在這個模式下收不到回應，所以不安裝，flent 會改用 ping。

- P2 完成（2026-12-23）：`bench/networks.sh` 建立 7 個測試網路，`bench/verify-networks.sh` 確認每個情境的 TCP 和 UDP 都通，server 停掉後就連不上。存證在 `p2-networks/evidence/20261223T034451Z/`，4 個步驟都是 `exit=0`。
  - rootless 的 `macvlan` 和 `ipvlan` 啟動失敗，因為 rootless 的網路環境裡沒有 `ens19`。
  - rootless 的 `x-macvlan` 能啟動，但接到的是 pasta 建立的同名 `ens18`，不是實體網卡，所以另一台主機連不到。

- P3 完成（2026-12-23）：`bench/run-case.sh` 執行單次測試，`bench/run-suite.py` 排定順序，`bench/summarize.py` 整理結果。存證在 `p3-runner/evidence/`。
  - 8 種測試都能產生有效結果。
  - 防呆檢查 8 項通過，包含同時執行兩個測試時，第二個會被拒絕。
  - 失敗的錄影也保留，原因是檢查腳本的預期值寫錯，以及錄影時受到其他操作干擾。

- P4 完成（2026-12-23）：415 次測試，存證在 `p4-validation/evidence/`。當時 `perf` 會拖慢測試（見 P6），以下的單機速度偏低，雜訊底線和工具對照以重驗的結果為準。
  - **雜訊底線**：10 次中離中位數最遠的一次，頻寬在 1.4% 以內、延遲大多在 4% 以內；例外是單機 `host` 的 sockperf，有一次偏離 27%。差異小於這些幅度的不下結論。單機 `pasta` 的頻寬本身就不穩定，會偏離 50–80%。
  - **netperf 對照 iperf3**：訊息大小相同（128 KB）時，`host` 差 0.8%，`bridge-j` 差 4.9%，合格。netperf 用 16 KB 時，`bridge-j` 只有 12 Gbit/s，128 KB 有 45 Gbit/s，所以單機頻寬一定要標明訊息大小。P5 加測 128 KB。
  - **轉送程式只用 CPU 0**：和「CPU 0、3」、「不限制」相比，延遲在三個情境都最低，跨主機頻寬沒有差別。單機 `pasta` 的頻寬在「不限制」時較高（0.41 對 0.19 Gbit/s），但三種都很慢，原因留到 P6。
  - **CPU 成本改用 cycles**：小流量時，相同負載的 CPU% 會量到 0.1–40%，cycles 的變動小很多。作廢規則也改看 cycles。
  - `TCP_RR` 的 netperf 延遲只有 1 µs 的精度，單機比較時改看每秒交易數。
  - **用新量法重驗**（`p4-validation/evidence/20261223T185041Z/`，80 次）：
    - netperf 對照 iperf3，訊息都是 128 KB：`host` 差 3.6%，`bridge-j` 差 1.7%，合格。
    - 10 次中離中位數最遠的一次：頻寬 4% 以內，`TCP_RR` 每秒交易數 1.3% 以內，sockperf 的 P50 5% 以內。
  - 期間 host-b 重開機換成和 host-a 相同的 kernel，用到它的測試全部重測，採用重測的結果。

- P5 完成（2026-12-23）：單機 234 種組合各 3 次，共 702 次，全部有效，存證在 `p5-coarse/evidence/20261223T141449Z/`。另有 1 次 `pasta` 的 `TCP_CRR` 出現 `Connection reset by peer`，重測後成功，失敗的紀錄保留。每組只有 3 次，而且 `perf` 會拖慢測試（見 P6），以下是線索，不是結論。
  - **`macvlan` 和 `ipvlan` 最快**：`TCP_RR` 每秒約 38,000 筆，`bridge` 約 37,000，`host` 約 35,000；CPU 成本也最低。
  - **`pasta` 的往返延遲約為其他情境的 3 倍**：`TCP_RR` 的 P50 是 74 µs，其他是 25–28 µs。
  - **`pasta` 不限速時只有 0.15–0.19 Gbit/s（訊息 16 KB 以上），限速 3 Gbit/s 的 3 次都跑到 3**（P6 發現限速也可能卡住）：client 在 10 秒內有 33 次 TCP 逾時重傳，時間都花在等待。
  - **rootless 比 rootful 稍慢**：`TCP_RR` 每秒少 2–5%，cycles 多約 8%。`host` 網路也一樣，所以不是網路類型造成的。
  - **訊息 1 KB 時，MTU 影響很大**：`bridge`（MTU 1500）1.4 Gbit/s，`bridge-j`（MTU 9000）4.8 Gbit/s。
  - **P5 發現的測量限制**：
    - iperf3 限速時和 sockperf 的 client 會空轉，占滿 CPU 2。這些測試的 cycles 各情境幾乎一樣，不能拿來比較 CPU 成本。
    - iperf3 UDP 的掉包，抽查 2 個情境都是 server 的接收緩衝區滿了（`RcvbufErrors`），不能說成網路掉包。
    - sockperf 的 P99.9 在低流量時每個情境都是 1.1–1.4 ms，包含 `host`，P6 確認是 client 的收、送兩個 thread 共用一顆 CPU 造成的。
  - **P6 要查的項目**：
    1. `pasta` 不限速時的封包在哪裡遺失，為什麼限速就正常。
    2. sockperf 的尾端延遲是不是 CPU 配置造成的，以及怎麼改。
    3. 固定流量的 CPU 成本要怎麼量，client 才不會空轉。
    4. rootless 為什麼在 `host` 網路也比較慢。
    5. `host` 為什麼比 `macvlan` 慢。
    6. 1 KB 訊息時 `bridge` 和 `bridge-j` 的差距。

- P6 完成（2026-12-23）：每個問題都用只改一個條件的對照實驗回答，存證在 `p6-rootcause/evidence/20261223T175227Z/`，火焰圖在 `results/20261223T175227Z-p6-flame/`。
  - **`perf` 會拖慢測試，P7 起改變量法**：`perf` 每秒取樣讓單機 `TCP_RR` 慢 31%、大訊息頻寬少 14%；`mpstat` 加 `pidstat` 對頻寬和 `TCP_RR` 沒有明顯影響；sockperf 的 P99 可能稍高（30.6 對 22.9 µs，5 次的範圍有重疊）。現在每組跑兩次負載，第一次只量速度，第二次才開 `perf` 量 cycles。
  - **`pasta` 單機大量傳輸會卡住**：
    - `pasta` 告訴 client 還能收多少時，只看 server 的接收視窗，沒有看自己送往 server 的緩衝區（passt 原始碼 `tcp.c` 的 `tcp_update_seqack_wnd`）。
    - 緩衝區滿了，送不進去的資料就被丟掉（依原始碼判斷，沒有直接追蹤到丟棄），client 要重傳。10 秒內量到 16 次送不完、31 次重傳逾時（全機計數，沒有只篩這條連線）、client 重傳 502 次，頻寬只有 0.16 Gbit/s。每次若等兩段逾時（約 0.2 加 0.4 秒），大部分時間都在等；這是推算，追蹤沒有記錄時間。
    - 縮小 client 的送出緩衝區（`-w 64K`）也有改善，0.76 Gbit/s，但送不完的次數反而是 46 次。
    - 加大 `pasta` 的送出緩衝區後，送不完的次數從 16 降到 1，頻寬升到 1.30 Gbit/s。仍然不快，剩下的原因在 P10 查清楚了。每種設定只追蹤一次，所以只能說緩衝區是重要原因之一。
    - 訊息 1 KB 時反而有 7.8–9.5 Gbit/s。推測是 client 送得比較慢，緩衝區不容易滿，沒有另外驗證。
    - iperf3 用 `-b` 限速 3 Gbit/s 時，有時正常，有時一樣卡住（這次只有 0.28）。
    - 這只發生在 client 和 server 都在同一台主機、經過 `pasta` 的情況；P4 的跨主機 `pasta` 跑得到 9.9 Gbit/s。
  - **rootless 比較慢，主要和 cgroup 層數有關**：`host` 網路的 rootless 比 rootful 慢 5%。把 rootful 的 container 放進同樣較深的 cgroup，也慢了 6%。2026-12-24 用指令數再驗證（`p6-rootcause/evidence/20261224T063551Z/`）：
    - 每多一層 cgroup，每筆 `TCP_RR` 約多 4,600 個指令，從 3 層到 7 層，每層多 4,200 到 5,300 個。
    - rootful 預設在第 3 層，每筆 62,889 個指令；rootless 預設在第 6 層，77,060 個。把 rootful 也放到第 6 層是 76,674 個，和 rootless 幾乎相同。
    - 多出來的時間應該是花在 kernel 排程器逐層更新 cgroup 的統計（依火焰圖和 kernel 的做法推斷，沒有單獨量）。這是每次切換程式都要付的成本，所以小訊息一來一回時最明顯。
  - **`host` 比 `macvlan` 慢，是因為主機的防火牆規則**：`host` 的流量要經過主機的 nftables 和連線追蹤，占 `TCP_RR` 約 12% 的 CPU。同樣走 `lo`，但換成 container 自己的 `lo`，就不經過這些規則，速度和 `macvlan` 相同，比 `host` 快 10%。
  - **1 KB 訊息的差距來自封包大小**：MTU 1500 時 client 每次平均交出 1.1 KB，MTU 9000 時 7.9 KB。同樣的資料量，MTU 1500 要處理約 7 倍的次數。
  - **sockperf 的尾端延遲是配置造成的**：client 從 1 顆 CPU 改成 2 顆，P99.9 從約 1,000–1,200 µs 降到 30–35 µs。正式的測試程式還有觀察工具共用 CPU 3，所以 sockperf 期間觀察工具改成只在頭尾各取一次：P99 穩定在約 20 µs，P99.9 仍有約 400 µs。單機比較看 P50 和 P99，不用 P99.9 下結論。
  - **限速時 client 不再空轉**：iperf3 TCP 改用 `--fq-rate`，client 的 cycles 從每秒 5,300M 降到約 420M。結果會標出實際速率占目標的比例，沒有達標的不拿來比較成本。UDP 沒有對應的做法，所以 UDP 不比較 CPU 成本。
  - **P7 不重測的項目**：連線數、其他訊息大小和 UDP 頻寬，只用 P5 的結果看趨勢。P5 裡除了 `pasta`，單機頻寬不隨連線數增加（client 和 server 都只有一顆 CPU），UDP 測到的是接收緩衝區。
  - **cycles 的限制**：全機 cycles 包含 CPU 閒置時的部分。`TCP_RR` 是一來一回，每筆的 cycles 大致和速度成反比，不能當成另一項證據；CPU 成本以固定 3 Gbit/s 的測試為準。
  - **未解的問題**：`pasta` 的 `TCP_CRR` 偶爾出現 `Connection reset by peer`，P5 有 1 次，P6 試跑又有 1 次，原因沒有查。
  - **不採用的資料**：P6 裡觀察工具對 `TCP_CRR` 的比較。實驗用隨機 port，短時間產生太多連線，主機的連線追蹤表滿了。P4、P5 期間沒有發生。
- **P7 第一輪完成**（2026-12-24，`results/20261223T193239Z-p7/`）：400 筆全部有效，第二輪在 host-a 重開機後執行，兩輪比較完才下結論。
  - **重複性**：`pasta` 以外，各組的總頻寬、tps 和每 byte cycles 的變異係數（標準差除以平均）都在 3% 以內。`pasta` 大訊息頻寬的變異係數是 13–37%，滿載延遲測試的頻寬是 9–13%。大訊息的原因是傳輸會停頓（見 P6）。
  - **重試**：3 組測試共重試 4 次，都是 `pasta` 的 `TCP_CRR`，錯誤是「Connection reset by peer」，都發生在量 CPU 成本的第二次負載。「CPU 0–3」有 3 次，「只用 CPU 0」有 1 次。原因還沒查。

- **P7 第二輪完成**（2026-12-24，`results/20261224T011043Z-p7/`）：host-a 重開機後自動執行，400 筆全部有效。
  - **每次開機的速度不同**：第二輪的 `TCP_RR`、`TCP_CRR` 幾乎都慢 4–8%，1 KB 訊息慢 3–20%。同一輪裡從頭到尾沒有變慢，各組的差異多在 2% 以內，所以比較像是開機時就決定的，但不能排除兩輪之間 hypervisor 有變化。
  - **不是走了不同的程式路徑**：`TCP_RR` 和 `TCP_CRR` 每筆執行的指令數，兩輪差距在 1% 以內（1 KB 訊息不是，`host` 每 byte 的指令多了 19%，所以它慢得更多）；變的是每個 cycle 完成的指令數，少了 6–10%。可能和 kernel 或記憶體在開機時的位置有關，也可能是 hypervisor 那一側，目前沒有證據區分。兩輪也不只差在重開機：第一輪時主機已經連續開機 8 天。
  - **相對關係大致不變**：以 rootful `host` 為 1，`TCP_RR` 的 `macvlan` 是 1.080 和 1.084，rootless `host` 是 0.950 和 0.952，`TCP_CRR` 的 `pasta` 兩輪都是 0.218。結論以同一次開機內的比例為主。
  - **不能下結論的差異**：1 KB 時 `bridge-j` 和 `macvlan` 的快慢、16 KB 時 `bridge` 和 `macvlan` 的快慢、1 KB 時 `bridge-j` 的 rootless 和 rootful 的快慢，兩輪都相反。
  - **統計要以「開機」為單位**：同一次開機的 5 次不能當成 10 次獨立的測量，否則信賴區間會太窄。只有兩次開機，絕對值的誤差只能粗估。
  - **重試**：3 組測試共 5 次，一樣都是 `pasta` 的 `TCP_CRR`。這次有 2 次發生在測速度的第一次負載，所以留下的速度是「沒有被重設」的那幾次，可能偏好。原因還沒查。
  - **離群值**：rootless `bridge` 的固定 3 Gbit/s 有 2 次成本偏高（2.79 和 3.66，其他約 2.28），`macvlan` 的 sockperf 有 1 次 P99 是 385 µs（其他約 18 µs），`pasta` 的 16 KB 有 1 次每 byte 14.6 cycles（其他約 6.5–7.2）。原因沒有查，資料保留，用中位數比較。
- **P8 的做法**：先粗掃 546 次（每次 10 秒），再正式測 360 次（7 種情境和模式，每組 5 次、每次 30 秒）。跨主機只在一次開機內測，所以同樣只看相對關係，差距小的標為不能下結論。CPU 成本只量 host-a，也就是 server 那一端。重試次數會和結果一起列出。
- P8 完成（2026-12-24）：粗掃 546 次、正式 360 次，最後全部有效。粗掃存證在 `p8-cross/evidence/20261224T063839Z/`，正式測量在 `p8-cross/evidence/20261224T105009Z/`，正式測量沒有重試。以下是正式測量的中位數，每組 5 次，只測了一次開機。除非另外註明，都是轉送程式固定在 CPU 0 的那一組。
  - **大訊息都碰到 10 Gbit/s 的網路上限**：16 KB 和 128 KB 都是 9.90 Gbit/s，只有 rootful `x-bridge` 是 9.41，因為封包大小受 MTU 1500 限制，標頭占的比例較高。rootless `x-bridge` 的 MTU 也是 1500，但連線由 `rootlessport` 在主機上接下，實體網路上仍是 9000 的封包，所以跑得到 9.90。1 KB 的訊息都在 7.2–7.3，rootful `x-bridge` 是 6.7。這表示網路是瓶頸，不表示各種網路一樣快。
  - **每秒建立連線的次數（`TCP_CRR`）差異清楚**：rootful `x-host` 3,542、rootless `x-host` 3,511、`x-macvlan` 3,630、rootful `x-bridge` 3,293、`x-bridge-j` 3,300、`x-pasta` 2,954、rootless `x-bridge` 1,959。同一組內的變異係數在 1.3% 以內。
  - **rootless `x-bridge` 的往返較慢**：`TCP_RR` 是 8,250，rootful 是 9,433，兩組的範圍沒有重疊。`x-pasta` 是 7,727。
  - **`x-host`、`x-macvlan`、`x-bridge-j` 的 `TCP_RR` 分不出高低**：同一組內的值就在 9,286 到 10,447 之間跳動，rootful 和 rootless `x-host` 的順序在粗掃和正式測量相反。單機看到的 rootless 慢 5%，跨主機從速度看不出來；但 server 端每筆的 cycles 仍高約 5%（93,300 對 88,900）。
  - **server 端的 CPU 成本**：限速 3 Gbit/s 時，每 byte 的 cycles 是 rootful `x-host` 3.2、`x-macvlan` 3.0、rootful `x-bridge` 3.9、rootless `x-bridge` 7.4、`x-pasta` 9.7。跑滿 9.9 Gbit/s 時差距縮小：1.9、1.7、2.5、3.4、4.0。轉送程式不限制 CPU 時，rootless `x-bridge` 的成本再高一些：限速時 7.9，跑滿時 3.9。
  - **`x-pasta` 雙向同時傳輸時不平均**：滿載延遲測試裡一個方向 10.4、另一個方向只有 2.4 Gbit/s，其他情境兩個方向都約 9.9（rootful `x-bridge` 約 9.4）。轉送程式不限制 CPU 時，較慢的方向升到 5.8，表示固定在一顆 CPU 是原因之一。
  - **UDP 不限速只有粗掃的資料**：每組 3 次，rootless `x-bridge` 0.34、`x-pasta` 0.48，其他 3.6–3.9 Gbit/s。只看趨勢。
  - **離群值**：rootful `x-host` 的 `TCP_RR` 有 1 次每筆 cycles 是其他的 1.9 倍，rootless `x-host` 的 sockperf 有 1 次是 1.5 倍；多組 sockperf 各有 1 到 2 次 P50 高約 8 µs。原因沒有查，資料保留，用中位數比較。
  - **粗掃有 7 組一開始沒跑成**：rootful Podman 啟動時會先保留 port，但沒有設 `SO_REUSEADDR`。前一個測試的連線結束後會停在 TIME_WAIT 60 秒，這段時間同一個 port 不能用，5 次重試在幾秒內就用完了。現在啟動前會先等這些連線消失（`bench/scenarios.sh`），補跑的 7 組都成功。其中 6 組和同組的其他次接近；rootful `x-bridge` 的 1 KB 是 5.90 Gbit/s，同組另外兩次是 6.72 和 5.89，正式測量是 6.70。
- P9 完成（2026-12-24）：統計程式在 `analysis/stats.py`，每一組比較的結果在 `analysis/out/comparisons.csv`，圖表和結論在網站的「測試結果」。
  - **判斷「有差異」的條件**：兩次開機方向相同、兩次的測量值都完全不重疊、兩次的差距都大於雜訊底線。符合的單機比較，Holm 校正後 p 都是 0.0028。
  - **p 值只當輔助**：檢定按開機分層，但開機只有兩次，不能代表所有開機。信賴區間只含同一次開機內的變動。
  - **跨主機只有一次開機、每組 5 次**：校正後 p 是 0.16 以上，統計上不顯著，只當成觀察。
  - **沒做的**：延遲的 CDF 圖和 Flent 的時間序列圖沒有做，火焰圖只留在 `results/`，沒有放上網站。
  - **已還原**：兩台都恢復自動更新、解除 kernel 套件鎖定（`casts/host-a/`、`casts/host-b/` 的 `61-restore-updates`），linger 是關的。網卡中斷固定在 CPU 0 的設定，下次重開機就會回到預設。

- P10 完成（2026-12-28）：查清楚單機 `pasta` 大量傳輸的瓶頸，存證在 `p10-pasta/evidence/` 的 `20261228T030811Z/` 和 `20261228T032011Z/`，取代 P6 對這一項的說明。
  - **瓶頸是等待，不是 CPU**：98% 以上的傳輸時間在停頓（超過 20 ms 沒有送出資料），`pasta` 的 CPU 最多約 5%。
  - **兩個機制**，都在 client 端的 `pasta`（`tcp.c`），server 收得比 client 送得慢時觸發：
    1. **忘了通知**：視窗小於一個 MSS、但不是 0 時，不會再啟動計時器檢查。之後視窗變大也沒有通知，client 等 persist timer（約 200 ms）。直接量到：client 的視窗 1,408 bytes，同時 `pasta` 的 socket 視窗 5,368,832，未確認 0。
    2. **丟資料**：本機連線的視窗直接用 `tcpi_snd_wnd`，不看送出緩衝區。`sendmsg` 只送出一部分，剩下的丟掉，client 等 RTO（約 200 ms，常接著再等 400 ms）。
  - **哪個是主因看 CPU 配置**（`20261228T032011Z/60-window-evidence.txt`，各 2 次）：不固定時 45 次停頓有 38 次是忘了通知；固定 CPU 0 時 36 次有 32 次是丟資料或接著的逾時。
  - **對照實驗**（`p10-pasta/patches/`，各 10 次，Gbit/s）：

    | 修改 | 不固定 CPU | 固定 CPU 0 |
    |---|---|---|
    | 不改 | 0.21–0.47 | 0.13–0.21 |
    | 只修丟資料（`window`） | 0.19–0.63 | 0.44–1.05 |
    | 只修忘了通知（`poll`） | 17.4–22.8 | 0.06–0.15 |
    | 兩個都修 | 22.1–22.9 | 12.8–13.4 |

  - **`30-timeline` 的計時器分類不可靠**：沒有篩連線，也沒留原始紀錄，改用 `60-window-evidence`。`dupack` 對照也不採用：沒有確認 client 收到幾個重複 ACK。
  - **修正版不能直接使用**：`window` 也影響低延遲的遠端連線，沒有量過代價；也沒有跑 passt 自己的測試。
  - **副作用檢查**（`20261228T040638Z/`）：server 暫停 8 秒，`pasta` 的 CPU 都約 1%；1 GiB 內容正確。恢復後原版 0.15、只修忘了通知 0.21、只修丟資料 17.5、兩個都修 17.3 Gbit/s，各 1 次。這裡需要的是修丟資料，平常傳輸需要的是修忘了通知，所以兩個都要修。
  - **client 用 `pasta` 連到別台主機**：原版 0.42–9.89（中位數 5.89），兩個都修 5.19–9.89（7.87），各 15 次；`host` 5 次都是 9.9。這是另一個問題，原因沒有查。
  - **回報上游的草稿**：`p10-pasta/upstream-report.md`，尚未寄出。
  - **預測成立**：只有 client 端的 `pasta`，在 server 的 CPU 上加一個空轉程式，原版 0.16–0.33，修正後 23.6–24.4，不經過 `pasta` 24.9–25.6。
  - **上游 `4f22a85`（2026-12-23）一樣**：0.12–0.19，加上修正後 12.9–13.1。
  - **避開的方法**：同一個 bridge；或 `pasta:-T,<port>` 走 splice，9.3–66 Gbit/s，每次高低交替，原因沒有查。`--mtu 1500` 沒有用。
  - **公開工具驗證**（`p11-verify/evidence/20261228T074438Z/`）：網站列的每個原因都改成可以直接貼上的指令，只用公開 image `docker.io/nicolaka/netshoot`，步驟寫在 `website/docs/verify.md`。`p10-pasta/evidence/20261228T073505Z/` 用的腳本 `pasta-proof.sh` 會隱藏指令、整理輸出，不適合當證明，已刪除，存證保留。
  - **沒有查的**：`TCP_CRR` 的 `Connection reset by peer`；client 端用 `pasta` 連到別台主機時為什麼忽快忽慢。

所有在 VM 上執行的步驟都寫成腳本並錄影，產出 `.cast` 和 `.txt`。P0、P1 用 `host-setup/record.sh`，P2 開始用 `tools/rec-publish.sh`。

**時間估算**：P4 約 1 小時；P5 約 3 小時（702 次）；P6 視異常數量而定，約 2–4 小時；P7 約 12 小時（分兩次，每輪 400 次）；P8 約 4 小時。量測合計約 21–23 小時，可以放在背景或夜間執行。

## 8. 產出

1. **總覽表**：每個情境、每個測項的中位數、信賴區間、相對 host 的百分比。
2. **頻寬圖**：連線數和訊息大小的掃描曲線，rootful 和 rootless 並排，畫一條 host = 100% 的參考線。
3. **延遲圖**：`TCP_RR` 和 sockperf 的延遲 CDF；Flent `rrul` 的滿載延遲。
4. **CPU 成本圖**：固定負載下的 CPU%，以及每 Gbit/s 或每筆交易的 cycles。
5. **rootful 和 rootless 差距表**：附顯著性和差異大小。
6. **火焰圖**：每個主要差異至少一張，說明時間花在哪裡。
7. **結論**：每一條都包含「差多少」和「為什麼」，並列出限制。

## 9. 預期假設（測完再驗證）

- H1：`host` 的 rootful 和 rootless 沒有顯著差異（同一個 network namespace）。
- H2：單機 `bridge` 的流量都在 kernel 內，rootful 和 rootless 差不多，大約是 host 的 80–95%。
- H3：`pasta` 經過 user-space 轉發，`TCP_RR`、`TCP_CRR` 和滿載延遲會明顯較差，每 Gbit/s 的 CPU 成本最高；但高 MTU 可能讓單條連線的頻寬不差。
- H4：`macvlan` 和 `ipvlan` 的延遲最接近 host。
- H5：rootless 的代價主要出現在「經過轉送程式的路徑」（`pasta`、`x-pasta` 和 rootless 的 `x-bridge`），而不是 rootless 本身。
- H6：單機測試的瓶頸是 CPU；跨主機測試的瓶頸可能是 virtio-net 或 Proxmox bridge。

## 10. 風險與限制

- **VM 雜訊**：用 `%steal` 監控、A/A 雜訊底線和跨開機測量處理。
- **單機與跨主機的意義不同**：單機測的是 namespace 和轉發的成本；跨主機只和跨主機的 `host` 基準比較。
- **只有 4 vCPU**：並行最多 4 條，無法像 Cilium 那樣測 32 條。
- **實體網路是 10 Gbit/s**：扣掉標頭後，TCP 的理論上限在 MTU 9000 約 9.9 Gbit/s，MTU 1500 約 9.4 Gbit/s。P4 的跨主機 `host` 已經跑到 9.9，所以跨主機頻寬相同只代表都跑滿網路，不代表成本相同；要比較延遲、每 Gbit/s 的 CPU 用量，以及固定速率下的結果。
- **kernel 版本**：兩台都是 6.8.0-155（host-b 在 2026-12-23 由 6.8.0-136 更新）。測量期間用 `host-setup/60-freeze-updates.sh` 暫停自動更新並鎖定 kernel，全部測完用 `61-restore-updates.sh` 恢復。
- **MTU 不一致**：`x-host` 走 MTU 9000 的實體網卡，`x-bridge` 是 1500，所以加上 `x-bridge-j`（9000）拆開網路類型和 MTU 的影響。
- **rootless 的 `x-bridge` 不經過 bridge**（2026-12-23 實測，`p2-networks/evidence/20261223T041932Z/`）：`rootlessport` 從 container 自己的 `lo` 連到 server。跨主機的 rootful 對 rootless，比的是 DNAT 和 `rootlessport` 兩種轉送方式，不是兩種 bridge。
- **轉送程式固定在 CPU 0 可能造成偏差**：實際使用時 Podman 不會這樣固定。P4 裡單機 `pasta` 固定後延遲較低，但頻寬也較低。P7 加測「不限制」，報告兩種都列。P4 的「CPU 0、3」和「不限制」會和觀察工具共用 CPU 3，每組也只有 5 次，所以 P4 只用來選預設值，不當作結論。
- **測完要還原**：兩台執行 `host-setup/61-restore-updates.sh`；host-a 為了開機後自動測量而開啟的 linger 要關掉。
- **沒有做 vCPU pinning**：Proxmox 可能把 vCPU 移到不同的實體核心，結果的變動會比較大。用交錯排序、`%steal` 監控和分兩次開機測量降低影響，報告要註明。
- **觀察工具本身的開銷**：量速度時只開 mpstat 和 pidstat；cycles 在另一次負載用 `perf stat` 量，那一次的速度不採用。

## 11. 參考資料

- Cilium CNI Performance Benchmark：netperf 的 `TCP_STREAM`、`TCP_RR`、`TCP_CRR`；單一連線和 32 條並行；以 host-to-host 為上限；CPU 正規化到固定頻寬；腳本在 `cilium/cilium-perf-networking`（Terraform、Ansible、kubenetbench）。
- `cilium connectivity perf`：netperf；預設測 `TCP_STREAM`、多條連線的 `TCP_STREAM` 和 `TCP_RR`；報告 min、mean、max、P50、P90、P99 和 OP/s。
- Cilium tuning guide：CPU governor 設為 performance、停用 irqbalance、固定網卡中斷。
- 以上 Cilium 資訊來自 DeepWiki（cilium/cilium）。

## 12. 待決事項

- [x] vCPU pinning：2026-12-23 決定先不做，報告要註明這個限制
- [x] 正式測量分兩次開機：2026-12-23 決定要做
- [x] rootless 轉送程式的 CPU 配置：2026-12-23 依 P4 結果決定只用 CPU 0
