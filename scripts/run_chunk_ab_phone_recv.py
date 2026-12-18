import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PHONE_IP = "10.95.38.184"
PORT = "61735"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
FILE_PATH = r"benchmark_assets\bench_10MB.dat"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("killall -9 benchmark_receiver benchmark_sender 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null")
    time.sleep(0.8)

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

def get_ticks(stat_str: str) -> int:
    f = stat_str.split()
    if len(f) >= 15:
        return int(f[13]) + int(f[14])
    return 0

def run_single(chunk_bytes: int, pair_num: int):
    cleanup()
    cond_before = get_wifi_conditions()
    t_start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())

    # Start phone receiver with BESIDE_CHUNK_SIZE
    start_cmd = f"export BESIDE_CHUNK_SIZE={chunk_bytes}; /data/local/tmp/benchmark_receiver {PORT} > /data/local/tmp/bench_recv.log 2>&1 &"
    run_adb(start_cmd)
    time.sleep(1.2)

    pid = run_adb("pidof benchmark_receiver")
    stat0 = run_adb(f"cat /proc/{pid}/stat")

    env = {"BESIDE_CHUNK_SIZE": str(chunk_bytes)}
    t0 = time.time()
    sender_res = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT}", PHONE_FP, FILE_PATH],
        capture_output=True,
        text=True,
        env=dict(os.environ, **env)
    )
    t1 = time.time()
    wall_duration = t1 - t0

    stat1 = run_adb(f"cat /proc/{pid}/stat")
    cond_after = get_wifi_conditions()

    # Parse sender output
    mbps_m = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", sender_res.stdout)
    stream_m = re.search(r"StreamThroughputMBs:\s*([\d\.]+)", sender_res.stdout)
    tls_m = re.search(r"CipherSuite:\s*([^\s,]+)", sender_res.stdout)

    mbps = float(mbps_m.group(1)) if mbps_m else (10.0 / wall_duration if wall_duration > 0 else 0.0)
    stream_mbps = float(stream_m.group(1)) if stream_m else mbps

    ticks0 = get_ticks(stat0)
    ticks1 = get_ticks(stat1)
    delta_ticks = max(0, ticks1 - ticks0)
    cpu_sec = delta_ticks / 100.0 # 100 CLK_TCK
    cpu_sec_per_mb = cpu_sec / 10.0 # 10 MB

    cleanup()

    return {
        "chunk_bytes": chunk_bytes,
        "chunk_kb": chunk_bytes // 1024,
        "pair": pair_num,
        "t_start": t_start,
        "wall_duration_sec": wall_duration,
        "mbps": mbps,
        "stream_mbps": stream_mbps,
        "delta_ticks": delta_ticks,
        "cpu_sec": cpu_sec,
        "cpu_sec_per_mb": cpu_sec_per_mb,
        "cipher_suite": tls_m.group(1) if tls_m else "TLS13_AES_256_GCM_SHA384",
        "cond_before": cond_before,
        "cond_after": cond_after,
    }

print("=================================================================", flush=True)
print("CHUNK SIZE BENCHMARK: 64 KB vs 256 KB (10 MB FILE, A/B INTERLEAVED, 10 PAIRS)", flush=True)
print("=================================================================", flush=True)

runs_64k = []
runs_256k = []
paired_diffs_cpu = []
paired_diffs_mbps = []

for pair in range(1, 11):
    print(f"\n--- Pair {pair:2}/10 ---", flush=True)

    # 64 KB
    r64 = run_single(65536, pair)
    runs_64k.append(r64)
    print(f"  [ 64 KB] Wall: {r64['wall_duration_sec']:.2f}s | Speed: {r64['mbps']:.2f} MB/s | CPU: {r64['cpu_sec']:.3f}s ({r64['cpu_sec_per_mb']:.4f} s/MB) | Ticks: {r64['delta_ticks']}", flush=True)
    time.sleep(1.5)

    # 256 KB
    r256 = run_single(262144, pair)
    runs_256k.append(r256)
    print(f"  [256 KB] Wall: {r256['wall_duration_sec']:.2f}s | Speed: {r256['mbps']:.2f} MB/s | CPU: {r256['cpu_sec']:.3f}s ({r256['cpu_sec_per_mb']:.4f} s/MB) | Ticks: {r256['delta_ticks']}", flush=True)
    time.sleep(1.5)

    paired_diffs_cpu.append(r64["cpu_sec_per_mb"] - r256["cpu_sec_per_mb"])
    paired_diffs_mbps.append(r256["mbps"] - r64["mbps"])

# Summary statistics
cpu_64_vals = [r["cpu_sec_per_mb"] for r in runs_64k]
cpu_256_vals = [r["cpu_sec_per_mb"] for r in runs_256k]
mbps_64_vals = [r["mbps"] for r in runs_64k]
mbps_256_vals = [r["mbps"] for r in runs_256k]

summary = {
    "runs_64k": runs_64k,
    "runs_256k": runs_256k,
    "paired_diffs_cpu": paired_diffs_cpu,
    "paired_diffs_mbps": paired_diffs_mbps,
    "stats": {
        "64k_cpu_median": statistics.median(cpu_64_vals),
        "64k_cpu_mean": statistics.mean(cpu_64_vals),
        "64k_cpu_stdev": statistics.stdev(cpu_64_vals) if len(cpu_64_vals) > 1 else 0.0,
        "256k_cpu_median": statistics.median(cpu_256_vals),
        "256k_cpu_mean": statistics.mean(cpu_256_vals),
        "256k_cpu_stdev": statistics.stdev(cpu_256_vals) if len(cpu_256_vals) > 1 else 0.0,
        "paired_cpu_diff_mean": statistics.mean(paired_diffs_cpu),
        "paired_cpu_diff_stdev": statistics.stdev(paired_diffs_cpu) if len(paired_diffs_cpu) > 1 else 0.0,
        "64k_mbps_median": statistics.median(mbps_64_vals),
        "64k_mbps_mean": statistics.mean(mbps_64_vals),
        "64k_mbps_stdev": statistics.stdev(mbps_64_vals) if len(mbps_64_vals) > 1 else 0.0,
        "256k_mbps_median": statistics.median(mbps_256_vals),
        "256k_mbps_mean": statistics.mean(mbps_256_vals),
        "256k_mbps_stdev": statistics.stdev(mbps_256_vals) if len(mbps_256_vals) > 1 else 0.0,
        "paired_mbps_diff_mean": statistics.mean(paired_diffs_mbps),
        "paired_mbps_diff_stdev": statistics.stdev(paired_diffs_mbps) if len(paired_diffs_mbps) > 1 else 0.0,
    }
}

with open("chunk_ab_benchmark_results.json", "w") as f:
    json.dump(summary, f, indent=2)

print("\n=================================================================", flush=True)
print("CHUNK BENCHMARK SUMMARY (N=10 pairs)", flush=True)
print("=================================================================", flush=True)
print(f"64 KB:  Median CPU: {summary['stats']['64k_cpu_median']:.4f} s/MB (Mean: {summary['stats']['64k_cpu_mean']:.4f} +/- {summary['stats']['64k_cpu_stdev']:.4f}) | Median Speed: {summary['stats']['64k_mbps_median']:.2f} MB/s")
print(f"256 KB: Median CPU: {summary['stats']['256k_cpu_median']:.4f} s/MB (Mean: {summary['stats']['256k_cpu_mean']:.4f} +/- {summary['stats']['256k_cpu_stdev']:.4f}) | Median Speed: {summary['stats']['256k_mbps_median']:.2f} MB/s")
print(f"Paired CPU Diff (64K - 256K): Mean = {summary['stats']['paired_cpu_diff_mean']:.4f} s/MB, StdDev = {summary['stats']['paired_cpu_diff_stdev']:.4f}")
print(f"Paired Speed Diff (256K - 64K): Mean = {summary['stats']['paired_mbps_diff_mean']:.2f} MB/s, StdDev = {summary['stats']['paired_mbps_diff_stdev']:.2f}")
print("Saved complete chunk benchmark dataset to chunk_ab_benchmark_results.json!")
