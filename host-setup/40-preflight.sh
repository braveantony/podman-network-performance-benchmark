#!/usr/bin/env bash
# 步驟 4（P0）：測量前的環境控制與記錄。每次正式測量前都要跑一次。
#   1. 把 virtio 網卡的中斷固定到 CPU 0（重開機後會還原）
#   2. 確認 irqbalance 沒有在跑
#   3. 取樣 %steal，判斷 hypervisor 的干擾程度
#   4. 把整個環境寫進 results-raw/env/<hostname>/env-<時間>.json
source "$(dirname "$0")/lib.sh"

IRQ_CPU=0            # PLAN 5 節：CPU 0 給系統、中斷、pasta
STEAL_SECONDS=10
STEAL_LIMIT=2        # 平均 %steal 超過這個值就警告（PLAN 5 節）
ROOT="$(cd "${HOST_SETUP_DIR}/.." && pwd)"
OUT_DIR="${ROOT}/results-raw/env/$(hostname -s)"
OUT="${OUT_DIR}/env-$(date +%Y%m%d-%H%M%S).json"

banner "步驟 4：測量前的環境控制與記錄（P0）"

section "CPU 與 hypervisor"
run_sh 'nproc; systemd-detect-virt; lscpu | grep -E "Model name|^CPU\(s\)|Thread|Hypervisor"'
run_sh 'ls /sys/devices/system/cpu/cpu0/cpufreq 2>/dev/null || echo "沒有 cpufreq：VM 裡無法調整 governor 和 C-states，報告中註明"'

section "irqbalance"
if systemctl list-unit-files irqbalance.service >/dev/null 2>&1; then
  run sudo systemctl stop irqbalance
  run systemctl is-active irqbalance || true
else
  echo "irqbalance 沒有安裝，不會搬動中斷"
fi

section "把 virtio 網卡的中斷固定到 CPU ${IRQ_CPU}"
mapfile -t irqs < <(awk '$NF ~ /^virtio[0-9]+-(input|output)/ {sub(":", "", $1); print $1}' /proc/interrupts)
if ((${#irqs[@]} == 0)); then
  echo "找不到 virtio 網卡中斷" >&2
  exit 1
fi
run_sh "grep -E 'virtio[0-9]+-(input|output)' /proc/interrupts"
for irq in "${irqs[@]}"; do
  run_sh "echo ${IRQ_CPU} | sudo tee /proc/irq/${irq}/smp_affinity_list >/dev/null"
done
run_sh "for i in ${irqs[*]}; do printf 'IRQ %s -> CPU %s\n' \$i \$(cat /proc/irq/\$i/smp_affinity_list); done"

section "記錄環境（含 ${STEAL_SECONDS} 秒 %steal 取樣）"
mkdir -p "${OUT_DIR}"
run_sh "python3 -I ${HOST_SETUP_DIR}/collect-env.py --steal-seconds ${STEAL_SECONDS} > ${OUT}"
echo "已寫入：${OUT#"${ROOT}/"}"

section "檢查結果"
run_sh "python3 -I - ${OUT} ${IRQ_CPU} ${STEAL_LIMIT} <<'EOF'
import json, sys
env = json.load(open(sys.argv[1])); irq_cpu = sys.argv[2]; limit = float(sys.argv[3])
problems = []
for i in env['interrupts']:
    if i['affinity'] != irq_cpu:
        problems.append(f\"IRQ {i['irq']} ({i['name']}) affinity={i['affinity']}\")
if env['irqbalance'] == 'active':
    problems.append('irqbalance 還在跑')
steal = env['cpu_sample']['per_cpu']['cpu']['steal_pct']
print(f\"CPU 數：{env['cpu']['count']}　平均 %steal：{steal}（上限 {limit}）\")
for name, nic in env['nics'].items():
    print(f\"{name}: mtu={nic['mtu']} driver={nic['driver']} queues={nic['rx_queues']}/{nic['tx_queues']}\")
if steal > limit:
    problems.append(f'%steal {steal} 超過 {limit}：hypervisor 干擾太大，請確認 Proxmox pinning 和其他 VM 負載')
if problems:
    print('!! 不合格：'); [print('   - ' + p) for p in problems]; sys.exit(1)
print('OK：環境可以開始測量')
EOF"
