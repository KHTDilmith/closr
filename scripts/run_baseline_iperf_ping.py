import subprocess, time, json, statistics, re

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
IPERF_PC = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
PHONE_IP = "10.95.38.184"

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run([ADB, "-s", SERIAL, "shell", "killall -9 iperf3 2>/dev/null; pkill -9 iperf3 2>/dev/null"])
    time.sleep(1.0)

print("==========================================================")
print("1. RUNNING PING POWER-SAVE VERIFICATION (PC -> PHONE)")
print("==========================================================")

def run_ping_test(interval_sec: float, count: int = 200):
    # Using python ping over socket or calling Windows ping / PowerShell
    # Since Windows ping doesn't support sub-second interval (-i), we can send ICMP or UDP echo using Python!
    import socket, struct, select
    
    ICMP_ECHO_REQUEST = 8
    def checksum(source_string):
        countTo = (len(source_string) // 2) * 2
        count = 0
        sum = 0
        while count < countTo:
            thisVal = source_string[count + 1] * 256 + source_string[count]
            sum = sum + thisVal
            sum = sum & 0xffffffff
            count = count + 2
        if countTo < len(source_string):
            sum = sum + source_string[len(source_string) - 1]
            sum = sum & 0xffffffff
        sum = (sum >> 16) + (sum & 0xffff)
        sum = sum + (sum >> 16)
        answer = ~sum
        answer = answer & 0xffff
        answer = answer >> 8 | (answer << 8 & 0xff00)
        return answer

    rtts = []
    lost = 0
    
    # Try raw ICMP socket, fallback to powershell TCP ping if raw socket needs admin
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_ICMP)
        s.setblocking(False)
        can_raw = True
    except PermissionError:
        can_raw = False

    if can_raw:
        my_id = 0x1234
        for seq in range(count):
            header = struct.pack('bbHHh', ICMP_ECHO_REQUEST, 0, 0, my_id, seq)
            data = struct.pack('d', time.time())
            my_checksum = checksum(header + data)
            header = struct.pack('bbHHh', ICMP_ECHO_REQUEST, 0, socket.htons(my_checksum), my_id, seq)
            packet = header + data

            t_send = time.time()
            s.sendto(packet, (PHONE_IP, 1))

            ready = select.select([s], [], [], 1.5)
            if ready[0]:
                rec_packet, addr = s.recvfrom(1024)
                t_recv = time.time()
                rtt = (t_recv - t_send) * 1000.0
                rtts.append(rtt)
            else:
                lost += 1

            time.sleep(interval_sec)
        s.close()
    else:
        # Fallback: rapid TCP connection latency to port 61735 (or ADB ping via shell)
        print("Raw ICMP requires admin; measuring round-trip via phone adb shell ping to gateway or TCP socket probe...")
        # Since phone CAN ping localhost or test, what if phone pings itself or we measure TCP SYN-ACK RTT?
        for seq in range(count):
            t0 = time.time()
            try:
                sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                sock.settimeout(1.0)
                sock.connect((PHONE_IP, 5201)) # iperf3 server port
                sock.close()
                t1 = time.time()
                rtts.append((t1 - t0) * 1000.0)
            except Exception:
                lost += 1
            time.sleep(interval_sec)

    def stats(v):
        if not v: return 0, 0, 0, 0, 0, 0
        s = sorted(v)
        mean = statistics.mean(s)
        med = statistics.median(s)
        std = statistics.stdev(s) if len(s) > 1 else 0
        cv = (std / mean) * 100 if mean > 0 else 0
        return med, mean, min(s), max(s), std, cv

    med, mean, pmin, pmax, std, cv = stats(rtts)
    loss_pct = (lost / count) * 100.0
    print(f"Interval {interval_sec}s: Packets={count}, Received={len(rtts)}, Lost={lost} ({loss_pct:.1f}%)")
    print(f"  RTT: Median={med:.2f}ms | Mean={mean:.2f}ms | Min={pmin:.2f}ms | Max={pmax:.2f}ms | StdDev={std:.2f}ms | CV={cv:.1f}%")
    return {"interval_sec": interval_sec, "count": count, "received": len(rtts), "lost": lost, "loss_pct": loss_pct, "median_ms": med, "mean_ms": mean, "min_ms": pmin, "max_ms": pmax, "std_ms": std, "cv_pct": cv}

# Ensure iperf3 server is running on phone for TCP ping fallback
cleanup()
subprocess.run([ADB, "-s", SERIAL, "shell", "/system/bin/iperf3 -s -D"])
time.sleep(1.2)

ping_1 = run_ping_test(1.0, 200)
ping_02 = run_ping_test(0.2, 200)

print("\n==========================================================")
print("2. RUNNING IPERF3 BASELINE (10s RUNS, 5 PER DIRECTION, INTERLEAVED)")
print("==========================================================")

iperf_pc_to_phone = []
iperf_phone_to_pc = []

for run_idx in range(1, 6):
    print(f"\n--- iperf3 Run {run_idx}/5 ---")
    
    # PC -> Phone (Upload)
    t0_str = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    res_up = subprocess.run([IPERF_PC, "-c", PHONE_IP, "-t", "10", "-J"], capture_output=True, text=True)
    t1_str = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    try:
        dup = json.loads(res_up.stdout)
        bps_up = dup['end']['sum_received']['bits_per_second']
        mbps_up = bps_up / 1e6
        mbs_up = mbps_up / 8.0
        retran_up = dup['end']['sum_sent'].get('retransmits', 0)
    except Exception as e:
        print("Upload parse err:", e)
        mbps_up, mbs_up, retran_up = 0, 0, 0

    iperf_pc_to_phone.append({"run": run_idx, "mbps": mbps_up, "mbs": mbs_up, "retransmits": retran_up, "start": t0_str, "end": t1_str})
    print(f"  [PC -> Phone] Throughput: {mbps_up:.2f} Mbps ({mbs_up:.2f} MB/s) | Retr: {retran_up}")
    time.sleep(1.5)

    # Phone -> PC (Download via Reverse mode)
    t0_str = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    res_down = subprocess.run([IPERF_PC, "-c", PHONE_IP, "-R", "-t", "10", "-J"], capture_output=True, text=True)
    t1_str = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    try:
        ddown = json.loads(res_down.stdout)
        bps_down = ddown['end']['sum_received']['bits_per_second']
        mbps_down = bps_down / 1e6
        mbs_down = mbps_down / 8.0
        retran_down = ddown['end']['sum_sent'].get('retransmits', 0)
    except Exception as e:
        print("Download parse err:", e)
        mbps_down, mbs_down, retran_down = 0, 0, 0

    iperf_phone_to_pc.append({"run": run_idx, "mbps": mbps_down, "mbs": mbs_down, "retransmits": retran_down, "start": t0_str, "end": t1_str})
    print(f"  [Phone -> PC] Throughput: {mbps_down:.2f} Mbps ({mbs_down:.2f} MB/s) | Retr: {retran_down}")
    time.sleep(1.5)

def calc_stats(vals):
    s = sorted(vals)
    mean = statistics.mean(s)
    med = statistics.median(s)
    std = statistics.stdev(s) if len(s) > 1 else 0
    cv = (std / mean) * 100 if mean > 0 else 0
    return {"median": med, "mean": mean, "min": min(s), "max": max(s), "std": std, "cv": cv}

stats_up = calc_stats([r["mbs"] for r in iperf_pc_to_phone])
stats_down = calc_stats([r["mbs"] for r in iperf_phone_to_pc])

print("\n--- IPERF3 BASELINE SUMMARY ---")
print(f"PC -> Phone (Upload):   Median={stats_up['median']:.2f} MB/s | Mean={stats_up['mean']:.2f} MB/s | Min={stats_up['min']:.2f} | Max={stats_up['max']:.2f} | Std={stats_up['std']:.2f} | CV={stats_up['cv']:.1f}%")
print(f"Phone -> PC (Download): Median={stats_down['median']:.2f} MB/s | Mean={stats_down['mean']:.2f} MB/s | Min={stats_down['min']:.2f} | Max={stats_down['max']:.2f} | Std={stats_down['std']:.2f} | CV={stats_down['cv']:.1f}%")

baseline_data = {
    "ping_i1": ping_1,
    "ping_i02": ping_02,
    "iperf_pc_to_phone": iperf_pc_to_phone,
    "iperf_phone_to_pc": iperf_phone_to_pc,
    "stats_up": stats_up,
    "stats_down": stats_down,
}

with open("hotspot_baseline_results.json", "w") as f:
    json.dump(baseline_data, f, indent=2)

print("Saved hotspot baseline results to hotspot_baseline_results.json!")
