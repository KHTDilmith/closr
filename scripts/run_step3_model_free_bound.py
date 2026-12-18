import subprocess, time, json, statistics, re, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
IPERF_PC = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
PHONE_IP = "10.95.38.184"
PORT_PHONE = "61735"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"

FOLDER_SRC = r"benchmark_assets\bench_small_folder"
SINGLE_SRC = r"benchmark_assets\bench_5MB.dat"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("killall -9 benchmark_receiver benchmark_sender iperf3 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null")
    time.sleep(0.8)

def run_bracket_iperf():
    # Start iperf3 server on phone
    run_adb("/system/bin/iperf3 -s -D")
    time.sleep(1.0)
    t_start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    res = subprocess.run([IPERF_PC, "-c", PHONE_IP, "-t", "3", "-J"], capture_output=True, text=True)
    t_end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    run_adb("killall -9 iperf3 2>/dev/null")
    try:
        d = json.loads(res.stdout)
        mbps = d['end']['sum_received']['bits_per_second'] / 1e6
        mbs = mbps / 8.0
        retr = d['end']['sum_sent'].get('retransmits', 0)
    except Exception:
        mbps, mbs, retr = 0.0, 0.0, 0
    return {"mbs": mbs, "mbps": mbps, "retransmits": retr, "start": t_start, "end": t_end}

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

def run_transfer(src_path: str, is_folder: bool, pair_idx: int):
    cleanup()
    cond_before = get_wifi_conditions()
    
    # 1. Bracket iperf before
    iperf_before = run_bracket_iperf()
    time.sleep(0.5)

    # 2. Start phone receiver
    run_adb("rm -f /data/local/tmp/bench_recv.log")
    run_adb(f"/data/local/tmp/benchmark_receiver {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    # 3. Transfer from PC
    t_start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    t0 = time.time()
    sender_proc = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, src_path],
        capture_output=True,
        text=True
    )
    t1 = time.time()
    t_end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    wall_duration = t1 - t0

    # Read receiver log
    time.sleep(0.5)
    run_adb("killall -9 benchmark_receiver 2>/dev/null")
    recv_log = run_adb("cat /data/local/tmp/bench_recv.log")

    # 4. Bracket iperf after
    iperf_after = run_bracket_iperf()
    cond_after = get_wifi_conditions()

    # Parse sender throughput
    mbps_m = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", sender_proc.stdout)
    speed_mbs = float(mbps_m.group(1)) if mbps_m else (5.12 / wall_duration if wall_duration > 0 else 0.0)

    # Parse receiver clock records
    gap_records = []
    # format: [GAP_RECEIVER_CLOCK] file_idx: {}, payload_ms: {:.3}, proc_ms: {:.3}, ack_ms: {:.3}, wire_idle_ms: {:.3}
    matches = re.findall(
        r"\[GAP_RECEIVER_CLOCK\] file_idx:\s*(\d+),\s*payload_ms:\s*([\d\.]+),\s*proc_ms:\s*([\d\.]+),\s*ack_ms:\s*([\d\.]+),\s*wire_idle_ms:\s*([\d\.]+)",
        recv_log
    )
    for m in matches:
        gap_records.append({
            "pair": pair_idx,
            "file_idx": int(m[0]),
            "payload_ms": float(m[1]),
            "proc_ms": float(m[2]),
            "ack_ms": float(m[3]),
            "wire_idle_ms": float(m[4]),
        })

    return {
        "pair": pair_idx,
        "variant": "folder" if is_folder else "single_file",
        "wall_duration_sec": wall_duration,
        "speed_mbs": speed_mbs,
        "t_start": t_start,
        "t_end": t_end,
        "iperf_before": iperf_before,
        "iperf_after": iperf_after,
        "cond_before": cond_before,
        "cond_after": cond_after,
        "gap_records": gap_records,
    }

print("=================================================================", flush=True)
print("MODEL-FREE BOUND: 50x100 KB FOLDER VS 1x5.12 MB SINGLE FILE")
print("10 INTERLEAVED PAIRS (BRACKETED BY IPERF3 BEFORE & AFTER)")
print("=================================================================", flush=True)

pairs_data = []
all_per_file_records = []

for pair in range(1, 11):
    print(f"\n--- PAIR {pair:2}/10 ---", flush=True)

    # 1. Folder (50x100 KB = 5,120,000 bytes)
    print("  Running Variant A: Folder (50 files)...", flush=True)
    res_folder = run_transfer(FOLDER_SRC, is_folder=True, pair_idx=pair)
    all_per_file_records.extend(res_folder["gap_records"])
    print(f"    [Folder] Duration: {res_folder['wall_duration_sec']:.3f}s | Speed: {res_folder['speed_mbs']:.2f} MB/s | iPerf: {res_folder['iperf_before']['mbs']:.2f} -> {res_folder['iperf_after']['mbs']:.2f} MB/s", flush=True)
    time.sleep(1.5)

    # 2. Single File (1x5.12 MB = 5,120,000 bytes)
    print("  Running Variant B: Single File (1 file)...", flush=True)
    res_single = run_transfer(SINGLE_SRC, is_folder=False, pair_idx=pair)
    print(f"    [Single] Duration: {res_single['wall_duration_sec']:.3f}s | Speed: {res_single['speed_mbs']:.2f} MB/s | iPerf: {res_single['iperf_before']['mbs']:.2f} -> {res_single['iperf_after']['mbs']:.2f} MB/s", flush=True)
    time.sleep(1.5)

    ratio = res_folder["wall_duration_sec"] / res_single["wall_duration_sec"] if res_single["wall_duration_sec"] > 0 else 0
    diff = res_folder["wall_duration_sec"] - res_single["wall_duration_sec"]
    print(f"  >>> Pair {pair} Result: T_folder={res_folder['wall_duration_sec']:.3f}s, T_single={res_single['wall_duration_sec']:.3f}s | Ratio (Speedup Bound) = {ratio:.2f}x | Diff = {diff:+.3f}s", flush=True)

    pairs_data.append({
        "pair": pair,
        "folder": res_folder,
        "single": res_single,
        "ratio": ratio,
        "diff_sec": diff,
    })

# Compute statistics
folder_times = [p["folder"]["wall_duration_sec"] for p in pairs_data]
single_times = [p["single"]["wall_duration_sec"] for p in pairs_data]
ratios = [p["ratio"] for p in pairs_data]
diffs = [p["diff_sec"] for p in pairs_data]

import math
def get_ci95(vals):
    m = statistics.mean(vals)
    s = statistics.stdev(vals) if len(vals) > 1 else 0.0
    se = s / math.sqrt(len(vals))
    # t critical for df=9 at 95% is 2.262
    ci = 2.262 * se
    return m, s, m - ci, m + ci

m_ratio, s_ratio, r_low, r_high = get_ci95(ratios)
m_diff, s_diff, d_low, d_high = get_ci95(diffs)

print("\n=================================================================", flush=True)
print("MODEL-FREE BOUND SUMMARY (N=10 INTERLEAVED PAIRS)")
print("=================================================================", flush=True)
print(f"Folder Duration:      Median={statistics.median(folder_times):.3f}s | Mean={statistics.mean(folder_times):.3f}s +/- {statistics.stdev(folder_times):.3f}s")
print(f"Single File Duration: Median={statistics.median(single_times):.3f}s | Mean={statistics.mean(single_times):.3f}s +/- {statistics.stdev(single_times):.3f}s")
print(f"Speedup Bound (T_folder / T_single): Mean = {m_ratio:.2f}x (95% CI: [{r_low:.2f}x, {r_high:.2f}x]) | Median = {statistics.median(ratios):.2f}x")
print(f"Paired Difference (T_folder - T_single): Mean = {m_diff:.3f}s (95% CI: [{d_low:.3f}s, {d_high:.3f}s])")

# Process per-file records
payload_vals = [r["payload_ms"] for r in all_per_file_records]
proc_vals = [r["proc_ms"] for r in all_per_file_records]
wire_idle_vals = [r["wire_idle_ms"] for r in all_per_file_records if r["file_idx"] > 0]
ack_vals = [r["ack_ms"] for r in all_per_file_records]

def p_stats(v):
    if not v: return 0, 0, 0, 0, 0
    s = sorted(v)
    med = s[len(s)//2]
    p90 = s[int(len(s)*0.90)]
    p99 = s[int(len(s)*0.98)]
    return med, statistics.mean(s), p90, p99, statistics.stdev(s) if len(s)>1 else 0

p_med, p_mean, p_p90, p_p99, p_std = p_stats(payload_vals)
pr_med, pr_mean, pr_p90, pr_p99, pr_std = p_stats(proc_vals)
w_med, w_mean, w_p90, w_p99, w_std = p_stats(wire_idle_vals)
a_med, a_mean, a_p90, a_p99, a_std = p_stats(ack_vals)

print("\n--- SINGLE-CLOCK RECEIVER BREAKDOWN (N=500 FILES ACROSS 10 RUNS) ---", flush=True)
print(f"Payload Flight Time: Median={p_med:.2f}ms | Mean={p_mean:.2f}ms | p90={p_p90:.2f}ms | p99={p_p99:.2f}ms")
print(f"Receiver Processing: Median={pr_med:.2f}ms | Mean={pr_mean:.2f}ms | p90={pr_p90:.2f}ms | p99={pr_p99:.2f}ms")
print(f"Wire-Idle Gap:       Median={w_med:.2f}ms | Mean={w_mean:.2f}ms | p90={w_p90:.2f}ms | p99={w_p99:.2f}ms")
print(f"Ack Send Time:       Median={a_med:.2f}ms | Mean={a_mean:.2f}ms | p90={a_p90:.2f}ms | p99={a_p99:.2f}ms")

# Save per-file CSV
with open("gap_per_file_hotspot.csv", "w") as f:
    f.write("pair,file_idx,payload_ms,proc_ms,ack_ms,wire_idle_ms\n")
    for r in all_per_file_records:
        f.write(f"{r['pair']},{r['file_idx']},{r['payload_ms']:.3f},{r['proc_ms']:.3f},{r['ack_ms']:.3f},{r['wire_idle_ms']:.3f}\n")

# Save summary JSON
out_summary = {
    "pairs": pairs_data,
    "stats": {
        "m_ratio": m_ratio,
        "ci95_ratio": [r_low, r_high],
        "m_diff": m_diff,
        "ci95_diff": [d_low, d_high],
        "folder_med": statistics.median(folder_times),
        "folder_mean": statistics.mean(folder_times),
        "single_med": statistics.median(single_times),
        "single_mean": statistics.mean(single_times),
        "per_file": {
            "payload_p50": p_med, "payload_mean": p_mean, "payload_p90": p_p90, "payload_p99": p_p99,
            "proc_p50": pr_med, "proc_mean": pr_mean, "proc_p90": pr_p90, "proc_p99": pr_p99,
            "wire_idle_p50": w_med, "wire_idle_mean": w_mean, "wire_idle_p90": w_p90, "wire_idle_p99": w_p99,
            "ack_p50": a_med, "ack_mean": a_mean, "ack_p90": a_p90, "ack_p99": a_p99,
        }
    }
}
with open("model_free_bound_results.json", "w") as f:
    json.dump(out_summary, f, indent=2)

print("\nSaved gap_per_file_hotspot.csv and model_free_bound_results.json successfully!")
