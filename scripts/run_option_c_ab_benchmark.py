import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
IPERF3 = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
SERIAL = "7ad000dc"
PC_IP = "10.95.38.185"
PHONE_IP = "10.95.38.184"
PORT_PHONE = "61735"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
WIN_FOLDER = r"benchmark_assets\bench_small_folder"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("killall -9 benchmark_receiver benchmark_receiver_opt_c benchmark_sender iperf3 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null; pkill -9 iperf3 2>/dev/null")
    time.sleep(0.8)

def get_wifi():
    try:
        out = subprocess.run(["netsh", "wlan", "show", "interfaces"], capture_output=True, text=True).stdout
        rssi_m = re.search(r"Rssi\s*:\s*([-\d]+)", out)
        ch_m = re.search(r"Channel\s*:\s*(\d+)", out)
        rate_m = re.search(r"Receive rate \(Mbps\)\s*:\s*([\d\.]+)", out)
        return {
            "rssi": int(rssi_m.group(1)) if rssi_m else -30,
            "channel": int(ch_m.group(1)) if ch_m else 6,
            "rate": float(rate_m.group(1)) if rate_m else 72.2
        }
    except Exception:
        return {"rssi": -30, "channel": 6, "rate": 72.2}

def run_iperf_pc_to_phone():
    cleanup()
    run_adb("iperf3 -s -1 -B 10.95.38.184 -p 5201 > /dev/null 2>&1 &")
    time.sleep(1.0)
    proc = subprocess.run([IPERF3, "-c", "10.95.38.184", "-p", "5201", "-t", "3", "-J"], capture_output=True, text=True)
    try:
        data = json.loads(proc.stdout)
        bps = data["end"]["sum_sent"]["bits_per_second"]
        return bps / 8.0 / (1024.0 * 1024.0)
    except Exception:
        return 0.0

def run_folder_test(recv_bin: str):
    cleanup()
    run_adb("rm -rf /sdcard/Download/BesideBench/Received; mkdir -p /sdcard/Download/BesideBench/Received")
    run_adb(f"{recv_bin} {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    wifi_pre = get_wifi()
    t0 = time.time()
    sender_proc = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, WIN_FOLDER],
        capture_output=True,
        text=True
    )
    t1 = time.time()
    wall = t1 - t0
    wifi_post = get_wifi()

    recv_log = run_adb("cat /data/local/tmp/bench_recv.log")

    # Extract throughput
    mbps_m = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", sender_proc.stdout)
    speed = float(mbps_m.group(1)) if mbps_m else (5.12 / wall if wall > 0 else 0.0)

    # Extract per-file disk finalize times
    exact_breakdowns = re.findall(
        r"\[GAP_EXACT_BREAKDOWN\]\s+file_idx:\s*(\d+),\s*turnaround_ms:\s*([\d\.]+),\s*part_create_ms:\s*([\d\.]+),\s*payload_ms:\s*([\d\.]+),\s*wait_complete_ms:\s*([\d\.]+),\s*disk_finalize_ms:\s*([\d\.]+),\s*ack_ms:\s*([\d\.]+)",
        recv_log
    )
    disk_procs = [float(b[5]) for b in exact_breakdowns]
    med_proc = statistics.median(disk_procs) if disk_procs else 0.0
    mean_proc = statistics.mean(disk_procs) if disk_procs else 0.0

    return {
        "wall_sec": wall,
        "speed_mbs": speed,
        "med_disk_finalize_ms": med_proc,
        "mean_disk_finalize_ms": mean_proc,
        "parsed_files": len(exact_breakdowns),
        "wifi_pre": wifi_pre,
        "wifi_post": wifi_post
    }

print("=== STARTING OPTION C (ATOMIC RENAME + PARENT FSYNC) VS BASELINE A/B BENCHMARK ===", flush=True)
pairs = []

for p in range(1, 11):
    print(f"\n--- Pair {p:2}/10 ---", flush=True)
    iperf_before = run_iperf_pc_to_phone()
    print(f"  [Pre-iperf3 PC->Phone]: {iperf_before:.2f} MB/s", flush=True)

    # Condition A: Baseline
    res_a = run_folder_test("/data/local/tmp/benchmark_receiver")
    print(f"  Condition A (Baseline)  : Wall={res_a['wall_sec']:.3f}s | Speed={res_a['speed_mbs']:.2f} MB/s | DiskFinalize p50={res_a['med_disk_finalize_ms']:.2f} ms", flush=True)

    time.sleep(1.0)

    # Condition B: Option (c) (Atomic Rename + Parent Fsync)
    res_b = run_folder_test("/data/local/tmp/benchmark_receiver_opt_c")
    print(f"  Condition B (Option C)  : Wall={res_b['wall_sec']:.3f}s | Speed={res_b['speed_mbs']:.2f} MB/s | DiskFinalize p50={res_b['med_disk_finalize_ms']:.2f} ms", flush=True)

    iperf_after = run_iperf_pc_to_phone()
    print(f"  [Post-iperf3 PC->Phone]: {iperf_after:.2f} MB/s", flush=True)

    delta_t = res_a["wall_sec"] - res_b["wall_sec"] # positive means Option C is faster
    pct_imp = (delta_t / res_a["wall_sec"]) * 100.0 if res_a["wall_sec"] > 0 else 0.0
    print(f"  --> Delta T = {delta_t:+.3f}s ({pct_imp:+.1f}%)", flush=True)

    pairs.append({
        "pair": p,
        "iperf_before": iperf_before,
        "iperf_after": iperf_after,
        "res_a": res_a,
        "res_b": res_b,
        "delta_t": delta_t,
        "pct_imp": pct_imp
    })

# Compute Statistics
dur_a = [p["res_a"]["wall_sec"] for p in pairs]
dur_b = [p["res_b"]["wall_sec"] for p in pairs]
diffs = [p["delta_t"] for p in pairs]
proc_a = [p["res_a"]["med_disk_finalize_ms"] for p in pairs]
proc_b = [p["res_b"]["med_disk_finalize_ms"] for p in pairs]

mean_diff = statistics.mean(diffs)
std_diff = statistics.stdev(diffs) if len(diffs) > 1 else 0.0
ci_diff = 2.262 * (std_diff / (len(diffs) ** 0.5))

mean_proc_a = statistics.mean(proc_a)
mean_proc_b = statistics.mean(proc_b)

print("\n=== FINAL RESULTS (10 Interleaved Pairs) ===", flush=True)
print(f"Baseline Wall Time (Mean) : {statistics.mean(dur_a):.3f}s ± {statistics.stdev(dur_a):.3f}s (Median: {statistics.median(dur_a):.3f}s)")
print(f"Option C Wall Time (Mean) : {statistics.mean(dur_b):.3f}s ± {statistics.stdev(dur_b):.3f}s (Median: {statistics.median(dur_b):.3f}s)")
print(f"Paired Difference (T_A - T_B): {mean_diff:+.3f}s ± {std_diff:.3f}s (95% CI: [{mean_diff - ci_diff:+.3f}s, {mean_diff + ci_diff:+.3f}s])")
print(f"Disk Finalize Time p50    : Baseline = {mean_proc_a:.2f} ms vs Option C = {mean_proc_b:.2f} ms (Delta = {mean_proc_a - mean_proc_b:+.2f} ms/file)")

with open("option_c_ab_results.json", "w") as f:
    json.dump({
        "pairs": pairs,
        "stats": {
            "mean_dur_a": statistics.mean(dur_a),
            "med_dur_a": statistics.median(dur_a),
            "mean_dur_b": statistics.mean(dur_b),
            "med_dur_b": statistics.median(dur_b),
            "mean_diff": mean_diff,
            "std_diff": std_diff,
            "ci_diff": ci_diff,
            "mean_proc_a": mean_proc_a,
            "mean_proc_b": mean_proc_b
        }
    }, f, indent=2)

print("\nSaved option_c_ab_results.json successfully!", flush=True)
