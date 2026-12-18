#!/usr/bin/env python3
"""記錄測量當下的主機環境，輸出一份 JSON 到 stdout。

只用 Python 標準函式庫和主機既有的命令（ip、ethtool、nft、podman），
不在主機上安裝測量工具。為了減少內部資訊，不記錄 MAC 和 IPv6 位址。

用法：collect-env.py [--steal-seconds N]
"""

import argparse
import datetime
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time

SYSCTLS = [
    "net.core.rmem_max", "net.core.wmem_max", "net.core.default_qdisc",
    "net.core.netdev_max_backlog", "net.core.busy_poll", "net.core.busy_read",
    "net.ipv4.tcp_congestion_control", "net.ipv4.tcp_rmem", "net.ipv4.tcp_wmem",
    "net.ipv4.tcp_mtu_probing", "net.ipv4.ip_forward", "net.ipv4.ping_group_range",
    "kernel.apparmor_restrict_unprivileged_userns",
]
VERSION_CMDS = {
    "podman": ["podman", "--version"],
    "crun": ["crun", "--version"],
    "conmon": ["conmon", "--version"],
    "netavark": ["/usr/local/libexec/podman/netavark", "--version"],
    "aardvark-dns": ["/usr/local/libexec/podman/aardvark-dns", "--version"],
    "pasta": ["pasta", "--version"],
}


def run(cmd):
    """執行命令並回傳 stdout；命令不存在或失敗時回傳 None。"""
    if shutil.which(cmd[0]) is None and not os.path.exists(cmd[0]):
        return None
    p = subprocess.run(cmd, capture_output=True, text=True)
    return p.stdout if p.returncode == 0 else None


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return None


def os_release():
    fields = {}
    for line in (read("/etc/os-release") or "").splitlines():
        k, _, v = line.partition("=")
        fields[k] = v.strip('"')
    return fields.get("PRETTY_NAME")


def cpu_info():
    cpuinfo = read("/proc/cpuinfo") or ""
    m = re.search(r"^model name\s*:\s*(.+)$", cpuinfo, re.M)
    model = m.group(1).strip() if m else None
    return {
        "model": model,
        "online": read("/sys/devices/system/cpu/online"),
        "count": os.cpu_count(),
        "pmu_available": "perfctr_core" in cpuinfo or "arch_perfmon" in cpuinfo,
        "cpufreq_available": os.path.isdir("/sys/devices/system/cpu/cpu0/cpufreq"),
    }


def mem_total_kib():
    m = re.search(r"MemTotal:\s+(\d+)", read("/proc/meminfo") or "")
    return int(m.group(1)) if m else None


def offloads(nic):
    out = run(["ethtool", "-k", nic])
    if out is None:
        return None
    result = {}
    for line in out.splitlines()[1:]:
        k, _, v = line.partition(":")
        if v:
            result[k.strip()] = v.strip()
    return result


def nics():
    addrs = {}
    out = run(["ip", "-j", "-4", "addr", "show"])
    for link in json.loads(out or "[]"):
        addrs[link["ifname"]] = [f'{a["local"]}/{a["prefixlen"]}' for a in link.get("addr_info", [])]
    result = {}
    for name in sorted(os.listdir("/sys/class/net")):
        if name == "lo":
            continue
        base = f"/sys/class/net/{name}"
        device = os.path.realpath(f"{base}/device") if os.path.exists(f"{base}/device") else None
        driver = os.path.realpath(f"{base}/device/driver") if device else None
        queues = os.listdir(f"{base}/queues") if os.path.isdir(f"{base}/queues") else []
        result[name] = {
            "mtu": int(read(f"{base}/mtu") or 0),
            "operstate": read(f"{base}/operstate"),
            "device": os.path.basename(device) if device else None,
            "driver": os.path.basename(driver) if driver else None,
            "rx_queues": sum(q.startswith("rx-") for q in queues),
            "tx_queues": sum(q.startswith("tx-") for q in queues),
            "ipv4": addrs.get(name, []),
            "offloads": offloads(name) if device else None,
        }
    return result


def interrupts():
    """virtio 網卡的中斷：每個 IRQ 的名稱、affinity、各 CPU 累計次數。"""
    lines = (read("/proc/interrupts") or "").splitlines()
    ncpu = len(lines[0].split()) if lines else 0
    result = []
    for line in lines[1:]:
        parts = line.split()
        if not parts or not parts[0].rstrip(":").isdigit():
            continue
        name = parts[-1]
        if not re.search(r"virtio\d+-(input|output)", name):
            continue
        irq = parts[0].rstrip(":")
        result.append({
            "irq": int(irq),
            "name": name,
            "affinity": read(f"/proc/irq/{irq}/smp_affinity_list"),
            "counts": [int(x) for x in parts[1:1 + ncpu]],
        })
    return result


def systemd_state(unit):
    out = subprocess.run(["systemctl", "is-active", unit], capture_output=True, text=True)
    return out.stdout.strip() or "unknown"


def sysctls():
    return {k: read("/proc/sys/" + k.replace(".", "/")) for k in SYSCTLS}


def versions():
    result = {}
    for name, cmd in VERSION_CMDS.items():
        out = run(cmd)
        result[name] = out.splitlines()[0].strip() if out else None
    return result


def nft_ruleset():
    out = run(["sudo", "-n", "nft", "list", "ruleset"])
    if out is None:
        return None
    return {
        "sha256": hashlib.sha256(out.encode()).hexdigest(),
        "tables": re.findall(r"^table (\S+ \S+)", out, re.M),
        "rules": sum(1 for l in out.splitlines() if l.startswith("\t\t") and not l.strip().startswith(("type ", "policy "))),
    }


def cpu_steal(seconds):
    """取樣 /proc/stat 兩次，算出每顆 CPU 的 %steal 和 %busy（不需要 sysstat）。"""
    def snap():
        rows = {}
        for line in (read("/proc/stat") or "").splitlines():
            if line.startswith("cpu"):
                name, *vals = line.split()
                rows[name] = [int(v) for v in vals]
        return rows

    a = snap()
    time.sleep(seconds)
    b = snap()
    result = {}
    for cpu in b:
        d = [y - x for x, y in zip(a[cpu], b[cpu])]
        total = sum(d[:8]) or 1  # user nice system idle iowait irq softirq steal
        result[cpu] = {
            "steal_pct": round(100 * d[7] / total, 2),
            "busy_pct": round(100 * (total - d[3] - d[4]) / total, 2),
        }
    return {"seconds": seconds, "per_cpu": result}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--steal-seconds", type=int, default=10)
    args = ap.parse_args()
    tz = datetime.timezone(datetime.timedelta(hours=8))
    env = {
        "schema": 1,
        "collected_at": datetime.datetime.now(tz).isoformat(timespec="seconds"),
        "hostname": platform.node().split(".")[0],
        "kernel": platform.release(),
        "os": os_release(),
        "virtualization": (run(["systemd-detect-virt"]) or "").strip() or None,
        "cpu": cpu_info(),
        "mem_total_kib": mem_total_kib(),
        "versions": versions(),
        "nics": nics(),
        "interrupts": interrupts(),
        "irqbalance": systemd_state("irqbalance"),
        "sysctl": sysctls(),
        "nft": nft_ruleset(),
        "cpu_sample": cpu_steal(args.steal_seconds),
    }
    json.dump(env, sys.stdout, indent=2, ensure_ascii=False)
    print()


if __name__ == "__main__":
    main()
