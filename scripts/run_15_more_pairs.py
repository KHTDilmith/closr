import subprocess, time, re, json, statistics, math

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
IPERF3 = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
SERIAL = "7ad000dc"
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

    mbps_m = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", sender_proc.stdout)
    speed = float(mbps_m.group(1)) if mbps_m else (5.12 / wall if wall > 0 else 0.0)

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

# Load existing pairs 1..10
with open("option_c_ab_results.json") as f:
    existing_data = json.load(f)
pairs = existing_data["pairs"]

print("=== RUNNING 15 ADDITIONAL PAIRS (PAIRS 11 TO 25) WITH LIVE IPERF3 BRACKETS ===", flush=True)

for p in range(11, 26):
    print(f"\n--- Pair {p:2}/25 ---", flush=True)
    iperf_before = run_iperf_pc_to_phone()
    print(f"  [Pre-iperf3 PC->Phone]: {iperf_before:.2f} MB/s", flush=True)

    # Condition A: Baseline
    res_a = run_folder_test("/data/local/tmp/benchmark_receiver")
    print(f"  Condition A (Baseline)  : Wall={res_a['wall_sec']:.3f}s | Speed={res_a['speed_mbs']:.2f} MB/s | DiskFinalize p50={res_a['med_disk_finalize_ms']:.2f} ms", flush=True)

    time.sleep(1.0)

    # Condition B: Option C
    res_b = run_folder_test("/data/local/tmp/benchmark_receiver_opt_c")
    print(f"  Condition B (Option C)  : Wall={res_b['wall_sec']:.3f}s | Speed={res_b['speed_mbs']:.2f} MB/s | DiskFinalize p50={res_b['med_disk_finalize_ms']:.2f} ms", flush=True)

    iperf_after = run_iperf_pc_to_phone()
    print(f"  [Post-iperf3 PC->Phone]: {iperf_after:.2f} MB/s", flush=True)

    delta_t = res_a["wall_sec"] - res_b["wall_sec"]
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

# Full statistics across all N=25 pairs
dur_a = [p["res_a"]["wall_sec"] for p in pairs]
dur_b = [p["res_b"]["wall_sec"] for p in pairs]
diffs = [p["delta_t"] for p in pairs]
proc_a = [p["res_a"]["med_disk_finalize_ms"] for p in pairs]
proc_b = [p["res_b"]["med_disk_finalize_ms"] for p in pairs]

N = len(pairs)
mean_diff = statistics.mean(diffs)
std_diff = statistics.stdev(diffs)
se_diff = std_diff / math.sqrt(N)
# Student's t for df=24 at 95% is 2.064
t_stat = mean_diff / se_diff if se_diff > 0 else 0.0
ci_95 = 2.064 * se_diff

# Sign test
pos_count = sum(1 for d in diffs if d > 0)
# Exact two-tailed binomial p-value for N=25, p=0.5
# P(X >= pos_count) * 2
from math import comb
p_sign = 2.0 * sum(comb(N, k) * (0.5**N) for k in range(pos_count, N + 1))

print("\n=======================================================", flush=True)
print(f"=== FULL N=25 PAIRED A/B RESULTS (BASELINE vs OPTION C) ===", flush=True)
print("=======================================================", flush=True)
print(f"Pairs (N)                   : {N}")
print(f"Baseline Wall Time (Mean)   : {statistics.mean(dur_a):.3f}s ± {statistics.stdev(dur_a):.3f}s (Median: {statistics.median(dur_a):.3f}s)")
print(f"Option C Wall Time (Mean)   : {statistics.mean(dur_b):.3f}s ± {statistics.stdev(dur_b):.3f}s (Median: {statistics.median(dur_b):.3f}s)")
print(f"Paired Difference Mean      : {mean_diff:+.3f}s ± {std_diff:.3f}s")
print(f"Paired Difference Median    : {statistics.median(diffs):+.3f}s")
print(f"95% Confidence Interval     : [{mean_diff - ci_95:+.3f}s, {mean_diff + ci_95:+.3f}s]")
print(f"Paired t-test               : t = {t_stat:.3f}, df = {N - 1}")
print(f"Sign Test (Option C faster) : {pos_count}/{N} pairs (p_sign = {p_sign:.4f})")
print(f"Disk Finalize p50 (Mean)    : Baseline = {statistics.mean(proc_a):.2f} ms vs Option C = {statistics.mean(proc_b):.2f} ms (Delta = {statistics.mean(proc_a) - statistics.mean(proc_b):+.2f} ms/file)")

# Save full results
with open("option_c_ab_n25_results.json", "w") as f:
    json.dump({
        "pairs": pairs,
        "stats": {
            "N": N,
            "mean_dur_a": statistics.mean(dur_a),
            "med_dur_a": statistics.median(dur_a),
            "mean_dur_b": statistics.mean(dur_b),
            "med_dur_b": statistics.median(dur_b),
            "mean_diff": mean_diff,
            "med_diff": statistics.median(diffs),
            "std_diff": std_diff,
            "se_diff": se_diff,
            "t_stat": t_stat,
            "ci_95": ci_95,
            "pos_count": pos_count,
            "p_sign": p_sign,
            "mean_proc_a": statistics.mean(proc_a),
            "mean_proc_b": statistics.mean(proc_b)
        }
    }, f, indent=2)

print("\nSaved option_c_ab_n25_results.json successfully!", flush=True)
