import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PC_IP = "10.95.38.185"
PHONE_IP = "10.95.38.184"
PORT_WIN = "61734"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_FILE = "/sdcard/Download/BesideBench/bench_10MB.dat"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "beside-cli.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_receiver.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("killall -9 benchmark_receiver benchmark_sender 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null")
    time.sleep(1.0)

def get_wifi_conditions():
    try:
        netsh_out = subprocess.run(["netsh", "wlan", "show", "interfaces"], capture_output=True, text=True).stdout
        sig_m = re.search(r"Signal\s*:\s*(\d+)%", netsh_out)
        rssi_m = re.search(r"Rssi\s*:\s*([-\d]+)", netsh_out)
        rate_m = re.search(r"Receive rate \(Mbps\)\s*:\s*([\d\.]+)", netsh_out)
        ch_m = re.search(r"Channel\s*:\s*(\d+)", netsh_out)
        pc_info = {
            "signal_pct": int(sig_m.group(1)) if sig_m else None,
            "rssi_dbm": int(rssi_m.group(1)) if rssi_m else None,
            "rx_mbps": float(rate_m.group(1)) if rate_m else None,
            "channel": int(ch_m.group(1)) if ch_m else None
        }
    except Exception:
        pc_info = {}
    return pc_info

def run_single_transfer(chunk_bytes: int):
    cleanup()
    cond_before = get_wifi_conditions()
    t_start = (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))

    # Start PC receiver with chunk size set
    env = os.environ.copy()
    env["BESIDE_CHUNK_SIZE"] = str(chunk_bytes)
    pc_recv = subprocess.Popen([r"target\release\benchmark_receiver.exe", PORT_WIN], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(1.2)

    # Launch phone sender stat script
    cmd = f"/data/local/tmp/bench_sender_stat.sh {chunk_bytes} {PC_IP} {PORT_WIN} {PC_FP} {PHONE_FILE}"
    t0 = time.time()
    phone_out = run_adb(cmd)
    t1 = time.time()
    wall_duration = t1 - t0

    time.sleep(0.5)
    cleanup()
    cond_after = get_wifi_conditions()

    # Parse output
    stat_match = re.search(r"FINAL_STAT:\s*(.+)", phone_out)
    exit_match = re.search(r"EXIT_CODE:\s*(\d+)", phone_out)
    mbps_match = re.search(r"([\d\.]+)\s*MB/s", phone_out)

    utime, stime = 0, 0
    if stat_match:
        fields = stat_match.group(1).split()
        if len(fields) >= 15:
            try:
                utime = int(fields[13])
                stime = int(fields[14])
            except Exception:
                pass

    total_ticks = utime + stime
    cpu_sec = total_ticks / 100.0  # 100 CLK_TCK per second
    cpu_sec_per_mb = cpu_sec / 10.0 # 10 MB payload

    mbps = float(mbps_match.group(1)) if mbps_match else (10.0 / wall_duration if wall_duration > 0 else 0.0)

    return {
        "chunk_bytes": chunk_bytes,
        "chunk_kb": chunk_bytes // 1024,
        "t_start": t_start,
        "wall_duration_sec": wall_duration,
        "mbps": mbps,
        "utime_ticks": utime,
        "stime_ticks": stime,
        "total_ticks": total_ticks,
        "cpu_sec": cpu_sec,
        "cpu_sec_per_mb": cpu_sec_per_mb,
        "cond_before": cond_before,
        "cond_after": cond_after,
        "raw_stat": stat_match.group(1) if stat_match else "",
    }

print("=================================================================", flush=True)
print("CHUNK SIZE BENCHMARK: 64 KB vs 256 KB (10 MB FILE, A/B INTERLEAVED, 10 RUNS EACH)", flush=True)
print("=================================================================", flush=True)

results_64k = []
results_256k = []
paired_diffs_cpu = []
paired_diffs_mbps = []

for pair in range(1, 11):
    print(f"\n--- Pair {pair:2}/10 ---", flush=True)
    
    # 64 KB run
    r64 = run_single_transfer(65536)
    results_64k.append(r64)
    print(f"  [64 KB]  Wall: {r64['wall_duration_sec']:.2f}s | Speed: {r64['mbps']:.2f} MB/s | CPU: {r64['cpu_sec']:.3f}s ({r64['cpu_sec_per_mb']:.4f} s/MB) | Ticks: {r64['total_ticks']}", flush=True)
    time.sleep(2.0)

    # 256 KB run
    r256 = run_single_transfer(262144)
    results_256k.append(r256)
    print(f"  [256 KB] Wall: {r256['wall_duration_sec']:.2f}s | Speed: {r256['mbps']:.2f} MB/s | CPU: {r256['cpu_sec']:.3f}s ({r256['cpu_sec_per_mb']:.4f} s/MB) | Ticks: {r256['total_ticks']}", flush=True)
    time.sleep(2.0)

    paired_diffs_cpu.append(r64['cpu_sec_per_mb'] - r256['cpu_sec_per_mb'])
    paired_diffs_mbps.append(r256['mbps'] - r64['mbps'])

# Save results
out_data = {
    "runs_64k": results_64k,
    "runs_256k": results_256k,
    "paired_diffs_cpu": paired_diffs_cpu,
    "paired_diffs_mbps": paired_diffs_mbps,
}
with open("chunk_ab_benchmark_results.json", "w") as f:
    json.dump(out_data, f, indent=2)

print("\n=================================================================", flush=True)
print("CHUNK BENCHMARK SUMMARY (N=10 pairs)", flush=True)
print("=================================================================", flush=True)
med_cpu_64 = statistics.median([r["cpu_sec_per_mb"] for r in results_64k])
med_cpu_256 = statistics.median([r["cpu_sec_per_mb"] for r in results_256k])
mean_cpu_64 = statistics.mean([r["cpu_sec_per_mb"] for r in results_64k])
mean_cpu_256 = statistics.mean([r["cpu_sec_per_mb"] for r in results_256k])

med_mbps_64 = statistics.median([r["mbps"] for r in results_64k])
med_mbps_256 = statistics.median([r["mbps"] for r in results_256k])
mean_mbps_64 = statistics.mean([r["mbps"] for r in results_64k])
mean_mbps_256 = statistics.mean([r["mbps"] for r in results_256k])

print(f"64 KB:  Median CPU-sec/MB: {med_cpu_64:.4f} (Mean: {mean_cpu_64:.4f}) | Median MB/s: {med_mbps_64:.2f} (Mean: {mean_mbps_64:.2f})")
print(f"256 KB: Median CPU-sec/MB: {med_cpu_256:.4f} (Mean: {mean_cpu_256:.4f}) | Median MB/s: {med_mbps_256:.2f} (Mean: {mean_mbps_256:.2f})")
print(f"Paired CPU Difference (64K - 256K): Mean={statistics.mean(paired_diffs_cpu):.4f}, StdDev={statistics.stdev(paired_diffs_cpu):.4f}")
print("Saved complete chunk benchmark dataset to chunk_ab_benchmark_results.json!")
