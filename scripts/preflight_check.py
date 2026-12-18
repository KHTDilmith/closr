import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"

print("=== PREFLIGHT CHECK 1: FIREWALL RULE ===")
p1 = subprocess.run(
    [
        "powershell",
        "-Command",
        "Get-NetFirewallRule -DisplayName BesideBench -ErrorAction"
        " SilentlyContinue | Select-Object Name, DisplayName, Enabled,"
        " Direction, Action, Profile | Format-List",
    ],
    capture_output=True,
    text=True,
)
print(p1.stdout.strip() if p1.stdout.strip() else "RULE NOT FOUND")

print("\n=== PREFLIGHT CHECK 2: LISTENING PORTS 61734 / 61735 ===")
p2 = subprocess.run(
    ["powershell", "-Command", "netstat -ano | findstr '61734 61735'"],
    capture_output=True,
    text=True,
)
print(
    p2.stdout.strip()
    if p2.stdout.strip()
    else "PORT CLEAN: Nothing listening on 61734 or 61735"
)

print("\n=== PREFLIGHT CHECK 3: PC WI-FI LINK ===")
p3 = subprocess.run(["netsh", "wlan", "show", "interfaces"], capture_output=True, text=True)
for line in p3.stdout.splitlines():
  if any(
      k in line
      for k in [
          "SSID",
          "Radio type",
          "Channel",
          "Receive rate",
          "Transmit rate",
          "Signal",
          "Rssi",
      ]
  ):
    print(line.strip())

print("\n=== PREFLIGHT CHECK 4: PHONE HOTSPOT LINK ===")
p4 = subprocess.run(
    [ADB, "shell", "ip addr show dev wlan1"], capture_output=True, text=True
)
print(p4.stdout.strip())

print("\n=== PREFLIGHT CHECK 5: STALE PROCESSES CLEANUP ===")
subprocess.run(["taskkill", "/F", "/IM", "Beside.exe"], capture_output=True)
subprocess.run(
    ["taskkill", "/F", "/IM", "benchmark_receiver.exe"], capture_output=True
)
subprocess.run(
    ["taskkill", "/F", "/IM", "benchmark_sender.exe"], capture_output=True
)
subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], capture_output=True)
subprocess.run(
    [
        ADB,
        "shell",
        "killall -9 benchmark_receiver benchmark_sender iperf3 2>/dev/null;"
        " pkill -9 benchmark_receiver 2>/dev/null; pkill -9 iperf3 2>/dev/null",
    ],
    capture_output=True,
)
print("Cleanup complete on both PC and Phone.")
