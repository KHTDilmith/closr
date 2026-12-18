import subprocess
import os
import sys
import time
import hashlib
import json

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
IPERF3_PC = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
PYTHON = sys.executable

def adb(cmd):
    full_cmd = [ADB, "-s", SERIAL] + cmd
    res = subprocess.run(full_cmd, capture_output=True, text=True, errors="replace")
    return res.stdout.strip()

def adb_shell(cmd_str):
    return adb(["shell", cmd_str])

def run_ps(cmd_str):
    full_cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", cmd_str]
    res = subprocess.run(full_cmd, capture_output=True, text=True, errors="replace")
    return res.stdout.strip()

print("Starting Phase 0 Preflight Checks...")
md_lines = []

def log(section, title, content):
    print(f"[{section}] {title}")
    md_lines.append(f"## {section} — {title}\n")
    md_lines.append("```text\n" + content.strip() + "\n```\n")

# Wake phone and keep awake
adb_shell("svc power stayon true")
adb_shell("input keyevent 224")
adb_shell("input keyevent 82")

# 0.1 Physical Device Verification
dev_props = {}
for p in [
    "ro.product.manufacturer", "ro.product.model", "ro.product.device",
    "ro.kernel.qemu", "ro.boot.qemu", "ro.hardware", "ro.build.characteristics",
    "ro.build.fingerprint", "ro.board.platform", "ro.soc.manufacturer", "ro.soc.model"
]:
    dev_props[p] = adb_shell(f"getprop {p}")

qemu_check = f"qemu: {dev_props.get('ro.kernel.qemu')} / {dev_props.get('ro.boot.qemu')}"
is_physical = (dev_props.get("ro.kernel.qemu") != "1") and (dev_props.get("ro.boot.qemu") != "1")
dev_out = f"Physical: {is_physical}\n" + "\n".join([f"{k} = {v}" for k, v in dev_props.items()])
log("0.1", "Physical Device Identity", dev_out)

# 0.2 Device Info (OS, Battery, Temp, Storage, RAM, CPU, APK)
os_release = adb_shell("getprop ro.build.version.release")
os_sdk = adb_shell("getprop ro.build.version.sdk")
batt = adb_shell("dumpsys battery")
thermals = adb_shell("cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || dumpsys thermalservice")
df_sd = adb_shell("df -h /sdcard")
meminfo = adb_shell("cat /proc/meminfo | head -n 5")
pkg_flags = adb_shell("dumpsys package com.beside.app | grep -E 'flags=\\[|pkgFlags'")

info_out = f"""Android: {os_release} (SDK {os_sdk})
Storage (/sdcard):
{df_sd}

RAM:
{meminfo}

Battery & Thermal:
{batt}
Thermal temp (mC): {thermals}

Installed Package com.beside.app Flags:
{pkg_flags}
"""
log("0.2", "Device State and Environment", info_out)

# 0.3 Network Verification
hotspot_wlan1 = adb_shell("ip addr show dev wlan1 2>/dev/null || echo 'wlan1 NOT FOUND'")
hotspot_ap0 = adb_shell("ip addr show dev ap0 2>/dev/null || echo 'ap0 NOT FOUND'")
phone_wlan0 = adb_shell("ip addr show dev wlan0")
phone_wifi_status = adb_shell("cmd wifi status 2>/dev/null || echo 'cmd wifi status failed'")
pc_wlan = run_ps("netsh wlan show interfaces")
vpn_check = run_ps("Get-Process *proton* -ErrorAction SilentlyContinue | Select-Object Id, ProcessName | Format-Table")

net_out = f"""Hotspot Check (Must be OFF):
wlan1: {hotspot_wlan1}
ap0: {hotspot_ap0}

Phone Wi-Fi (wlan0):
{phone_wlan0}
{phone_wifi_status}

PC Wi-Fi Interfaces:
{pc_wlan}

Proton VPN Running Check:
{vpn_check if vpn_check else 'No Proton VPN process running.'}
"""
log("0.3", "Network & Interface Verification", net_out)

# Ping test
pc_ping = run_ps("Test-Connection -ComputerName 192.168.1.21 -Count 5 | Format-Table")
phone_ping = adb_shell("ping -c 5 192.168.1.20")
log("0.3b", "Ping Connectivity (PC <-> Phone)", f"PC -> Phone:\n{pc_ping}\n\nPhone -> PC:\n{phone_ping}")

# 0.4 Firewall & Inbound Port Probe
fw_rule = run_ps("Get-NetFirewallRule -DisplayName BesideBench -ErrorAction SilentlyContinue | Select-Object Name, DisplayName, Enabled, Direction, Action, Profile | Format-List")
listening_ports = run_ps("netstat -ano | findstr '61734 61735'")
log("0.4", "Firewall Rules & Port Status", f"BesideBench Firewall Rule:\n{fw_rule if fw_rule else 'NOT FOUND'}\n\nActive Listening on 61734/61735:\n{listening_ports if listening_ports else 'Clean (None)'}")

# 0.5 USB Isolation & Drift
fwd_list = subprocess.run([ADB, "-s", SERIAL, "forward", "--list"], capture_output=True, text=True).stdout.strip()
rev_list = subprocess.run([ADB, "-s", SERIAL, "reverse", "--list"], capture_output=True, text=True).stdout.strip()
route_to_pc = adb_shell("ip route get 192.168.1.20")

rx_pre = int(adb_shell("cat /sys/class/net/wlan0/statistics/rx_bytes") or "0")
tx_pre = int(adb_shell("cat /sys/class/net/wlan0/statistics/tx_bytes") or "0")
t0 = time.time()
print("Measuring 60s idle wlan0 drift...")
time.sleep(60)
t1 = time.time()
rx_post = int(adb_shell("cat /sys/class/net/wlan0/statistics/rx_bytes") or "0")
tx_post = int(adb_shell("cat /sys/class/net/wlan0/statistics/tx_bytes") or "0")
duration = t1 - t0

rx_drift_rate = (rx_post - rx_pre) / duration
tx_drift_rate = (tx_post - tx_pre) / duration

iso_out = f"""adb forward --list:
{fwd_list if fwd_list else '[EMPTY - OK]'}

adb reverse --list:
{rev_list if rev_list else '[EMPTY - OK]'}

Route from Phone to PC:
{route_to_pc}

60s Idle Drift on Phone wlan0:
Duration: {duration:.2f} s
RX Delta: {rx_post - rx_pre} B ({rx_drift_rate:.1f} B/s)
TX Delta: {tx_post - tx_pre} B ({tx_drift_rate:.1f} B/s)
"""
log("0.5", "USB Isolation and 60s Idle Drift Baseline", iso_out)

with open("preflight.md", "w", encoding="utf-8") as f:
    f.write("# PHASE 0 PREFLIGHT REPORT\n*Generated: " + time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()) + "*\n\n" + "\n".join(md_lines))

print("Phase 0 preflight hardware/network check complete. Output written to preflight.md.")
