import subprocess, time, re

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PC_IP = "192.168.1.20"
PHONE_IP = "192.168.1.21"
PORT = "61734"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_FP = "b1e179399fddd9644eca9d5d755a3fc2c29975252635ea2e5962f663c0b27583"
PHONE_CONFIG = "/data/local/tmp/bench_config"
PHONE_10MB = "/sdcard/Download/BesideBench/bench_10MB.dat"
WIN_10MB = r"benchmark_assets\bench_10MB.dat"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def get_proc_stat(pid: int):
    out = run_adb(f"cat /proc/{pid}/stat")
    parts = out.split()
    if len(parts) >= 15:
        # field 14: utime, field 15: stime
        utime = int(parts[13])
        stime = int(parts[14])
        return utime, stime
    return 0, 0

print("==================================================================")
print("DEEP CPU MEASUREMENT & PER-THREAD PROFILE (PHYSICAL REDMI NOTE 11)")
print("==================================================================\n")

# --- 1. IPERF3 CPU MEASUREMENT ---
print("[1] Measuring iperf3 CPU on phone (10s TCP transfer)...")
# Start Windows iperf server
srv = subprocess.Popen([r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe", "-s", "-p", "5201", "-1"], stdout=subprocess.DEVNULL)
time.sleep(1.0)

# Start iperf on phone in background
run_adb("/system/bin/iperf3 -c 192.168.1.20 -p 5201 -t 10 > /data/local/tmp/iperf.log 2>&1 &")
time.sleep(1.0)
iperf_pid_str = run_adb("pidof iperf3")
iperf_pid = int(iperf_pid_str.split()[0]) if iperf_pid_str else None

if iperf_pid:
    u1, s1 = get_proc_stat(iperf_pid)
    # capture top -H
    top_iperf = run_adb(f"top -H -b -n 5 -p {iperf_pid}")
    time.sleep(5.0)
    u2, s2 = get_proc_stat(iperf_pid)
    delta_ticks = (u2 - u1) + (s2 - s1)
    cpu_sec = delta_ticks / 100.0
    print(f"  iperf3 PID {iperf_pid}: CPU ticks = {delta_ticks} ({cpu_sec:.2f} s CPU time over 5s sample)")
    print("  iperf3 top -H sample:")
    for line in top_iperf.splitlines()[:8]:
        print("   ", line)
else:
    print("  Failed to find iperf3 PID")

try: srv.kill()
except: pass
time.sleep(2.0)

# --- 2. PHONE AS SENDER (10 MB transfer) ---
print("\n[2] Measuring Phone as Sender (benchmark_sender -> PC)...")
recv_proc = subprocess.Popen([r"target\release\beside-cli.exe", PORT], stdout=subprocess.DEVNULL)
time.sleep(1.2)

# Start sender on phone in background
sender_cmd = f"/data/local/tmp/benchmark_sender {PC_IP}:{PORT} {PC_FP} {PHONE_10MB} {PHONE_CONFIG} 'Phone Bench' > /data/local/tmp/sender.log 2>&1 &"
run_adb(sender_cmd)
time.sleep(0.5)

sender_pid_str = run_adb("pidof benchmark_sender")
sender_pid = int(sender_pid_str.split()[0]) if sender_pid_str else None

if sender_pid:
    u1, s1 = get_proc_stat(sender_pid)
    top_sender = run_adb(f"top -H -b -n 5 -p {sender_pid}")
    # Wait until finished
    while run_adb("pidof benchmark_sender"):
        time.sleep(0.5)
    u2, s2 = get_proc_stat(sender_pid)
    delta_ticks = (u2 - u1) + (s2 - s1)
    cpu_sec = delta_ticks / 100.0
    cpu_sec_per_mb = cpu_sec / 10.0
    print(f"  benchmark_sender PID {sender_pid}: Total CPU time = {cpu_sec:.3f} s ({cpu_sec_per_mb:.4f} CPU-sec/MB)")
    print("  Sender top -H sample:")
    for line in top_sender.splitlines()[:10]:
        print("   ", line)
else:
    print("  Failed to find benchmark_sender PID")

recv_proc.terminate()
time.sleep(2.0)

# --- 3. PHONE AS RECEIVER (com.beside.app receiving 10 MB from PC) ---
print("\n[3] Measuring Phone as Receiver (com.beside.app receiving 10 MB)...")
beside_pid_str = run_adb("pidof com.beside.app")
beside_pid = int(beside_pid_str.split()[0]) if beside_pid_str else None

if beside_pid:
    u1, s1 = get_proc_stat(beside_pid)
    
    # Start auto-tap in background
    run_adb("sh -c 'for i in $(seq 1 20); do input tap 730 1688; sleep 0.4; done &' >/dev/null 2>&1")
    
    # Run PC sender in background
    pc_sender = subprocess.Popen([r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT}", PHONE_FP, WIN_10MB], stdout=subprocess.PIPE, text=True)
    
    time.sleep(1.0)
    top_recv = run_adb(f"top -H -b -n 6 -p {beside_pid}")
    
    out, _ = pc_sender.communicate()
    u2, s2 = get_proc_stat(beside_pid)
    delta_ticks = (u2 - u1) + (s2 - s1)
    cpu_sec = delta_ticks / 100.0
    cpu_sec_per_mb = cpu_sec / 10.0
    
    m_dur = re.search(r"StreamDurationSec:\s*([\d\.]+)", out)
    dur = float(m_dur.group(1)) if m_dur else 10.0
    print(f"  com.beside.app PID {beside_pid}: Total CPU time = {cpu_sec:.3f} s ({cpu_sec_per_mb:.4f} CPU-sec/MB over {dur:.2f}s transfer)")
    print("  Receiver top -H sample during transfer:")
    for line in top_recv.splitlines()[:12]:
        print("   ", line)
else:
    print("  Failed to find com.beside.app PID")
