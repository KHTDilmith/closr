import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
IPERF3 = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
SERIAL = "7ad000dc"
PC_IP = "192.168.1.20"
PHONE_IP = "192.168.1.21"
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
    run_adb("killall -9 benchmark_receiver benchmark_receiver_opt_c benchmark_receiver_nodelay benchmark_sender iperf3 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null; pkill -9 iperf3 2>/dev/null")
    time.sleep(0.8)

def get_wifi():
    try:
        out = subprocess.run(["netsh", "wlan", "show", "interfaces"], capture_output=True, text=True).stdout
        rssi_m = re.search(r"Rssi\s*:\s*([-\d]+)", out)
        ch_m = re.search(r"Channel\s*:\s*(\d+)", out)
        rate_m = re.search(r"Receive rate \(Mbps\)\s*:\s*([\d\.]+)", out)
        return {
            "rssi": int(rssi_m.group(1)) if rssi_m else -56,
            "channel": int(ch_m.group(1)) if ch_m else 3,
            "rate": float(rate_m.group(1)) if rate_m else 57.8
        }
    except Exception:
        return {"rssi": -56, "channel": 3, "rate": 57.8}

def run_iperf():
    cleanup()
    run_adb("iperf3 -s -1 -B 192.168.1.21 -p 5201 > /dev/null 2>&1 &")
    time.sleep(1.0)
    proc = subprocess.run([IPERF3, "-c", "192.168.1.21", "-p", "5201", "-t", "3", "-J"], capture_output=True, text=True)
    try:
        data = json.loads(proc.stdout)
        bps = data["end"]["sum_sent"]["bits_per_second"]
        retr = data["end"]["sum_sent"].get("retransmits", 0)
        return (bps / 8.0 / (1024.0 * 1024.0), retr)
    except Exception:
        return (0.0, 0)

def run_transfer(target_path: str):
    cleanup()
    # Wipe destination directory to ensure NO collision lookups
    run_adb("rm -rf /sdcard/Download/BesideBench/Received; mkdir -p /sdcard/Download/BesideBench/Received")
    run_adb(f"/data/local/tmp/benchmark_receiver {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    t0 = time.time()
    proc = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, target_path],
        capture_output=True,
        text=True
    )
    wall_duration = time.time() - t0
    run_adb("killall -9 benchmark_receiver 2>/dev/null")
    recv_log = run_adb("cat /data/local/tmp/bench_recv.log")

    # Extract timings from sender output
    sender_out = proc.stdout
    # complete_to_ack matches
    rtt_matches = re.findall(r"\[GAP_SENDER_ROUNDTRIP\]\s+file_idx:\s*(\d+),\s*complete_to_ack_ms:\s*([\d\.]+)", sender_out)
    prep_matches = re.findall(r"\[GAP_SENDER_PREP\]\s+file_idx:\s*(\d+),\s*sender_prep_ms:\s*([\d\.]+)", sender_out)
    
    rtts = [float(m[1]) for m in rtt_matches]
    preps = [float(m[1]) for m in prep_matches]

    # Extract receiver breakdown matches
    breakdown_matches = re.findall(
        r"\[GAP_EXACT_BREAKDOWN\]\s+file_idx:\s*(\d+),\s*turnaround_ms:\s*([\d\.]+),\s*part_create_ms:\s*([\d\.]+),\s*payload_ms:\s*([\d\.]+),\s*wait_complete_ms:\s*([\d\.]+),\s*disk_finalize_ms:\s*([\d\.]+),\s*ack_ms:\s*([\d\.]+)",
        recv_log
    )
    disk_p50 = statistics.median([float(m[5]) for m in breakdown_matches]) if breakdown_matches else 0.0

    return {
        "wall_sec": wall_duration,
        "rtts": rtts,
        "rtt_p50": statistics.median(rtts) if rtts else 0.0,
        "rtt_p90": sorted(rtts)[int(len(rtts)*0.9)] if len(rtts) >= 10 else (max(rtts) if rtts else 0.0),
        "preps": preps,
        "prep_p50": statistics.median(preps) if preps else 0.0,
        "prep_p90": sorted(preps)[int(len(preps)*0.9)] if len(preps) >= 10 else (max(preps) if preps else 0.0),
        "disk_p50": disk_p50,
        "stdout": sender_out
    }

print("=== Starting 10 Interleaved Pairs on Home Wi-Fi (Slt wifi, 192.168.1.x) ===", flush=True)

pairs_data = []

for pair_idx in range(1, 11):
    print(f"\n--- Pair {pair_idx}/10 ---", flush=True)
    wifi_pre = get_wifi()
    iperf_pre, retr_pre = run_iperf()
    print(f"  Pre-iperf3: {iperf_pre:.2f} MB/s (retr: {retr_pre})", flush=True)

    # 1. Folder 50x100 KB
    print("  Running Folder 50x100 KB...", flush=True)
    folder_res = run_transfer(FOLDER_SRC)
    print(f"    Folder Wall: {folder_res['wall_sec']:.3f} s | Disk p50: {folder_res['disk_p50']:.2f} ms | RTT p50: {folder_res['rtt_p50']:.2f} ms | Prep p50: {folder_res['prep_p50']:.3f} ms", flush=True)

    time.sleep(1.0)

    # 2. Single 5.12 MB
    print("  Running Single 5.12 MB...", flush=True)
    single_res = run_transfer(SINGLE_SRC)
    print(f"    Single Wall: {single_res['wall_sec']:.3f} s | Disk p50: {single_res['disk_p50']:.2f} ms", flush=True)

    iperf_post, retr_post = run_iperf()
    print(f"  Post-iperf3: {iperf_post:.2f} MB/s (retr: {retr_post})", flush=True)

    ratio = folder_res["wall_sec"] / single_res["wall_sec"] if single_res["wall_sec"] > 0 else 0.0
    diff = folder_res["wall_sec"] - single_res["wall_sec"]

    pairs_data.append({
        "pair": pair_idx,
        "iperf_pre_mbs": iperf_pre,
        "iperf_post_mbs": iperf_post,
        "folder_wall_sec": folder_res["wall_sec"],
        "folder_disk_p50": folder_res["disk_p50"],
        "folder_rtt_p50": folder_res["rtt_p50"],
        "folder_rtt_p90": folder_res["rtt_p90"],
        "folder_prep_p50": folder_res["prep_p50"],
        "folder_prep_p90": folder_res["prep_p90"],
        "single_wall_sec": single_res["wall_sec"],
        "single_disk_p50": single_res["disk_p50"],
        "ratio": ratio,
        "diff_sec": diff,
        "wifi": wifi_pre
    })
    time.sleep(1.0)

with open("wifi_interleaved_pairs_results.json", "w", encoding="utf-8") as f:
    json.dump(pairs_data, f, indent=2)

print("\n=== All 10 Pairs Finished! Summary ===", flush=True)
folder_walls = [p["folder_wall_sec"] for p in pairs_data]
single_walls = [p["single_wall_sec"] for p in pairs_data]
ratios = [p["ratio"] for p in pairs_data]
diffs = [p["diff_sec"] for p in pairs_data]
rtt_p50s = [p["folder_rtt_p50"] for p in pairs_data]
prep_p50s = [p["folder_prep_p50"] for p in pairs_data]

print(f"Folder Wall : Mean = {statistics.mean(folder_walls):.3f}s | Median = {statistics.median(folder_walls):.3f}s | SD = {statistics.stdev(folder_walls):.3f}s")
print(f"Single Wall : Mean = {statistics.mean(single_walls):.3f}s | Median = {statistics.median(single_walls):.3f}s | SD = {statistics.stdev(single_walls):.3f}s")
print(f"Ratio (F/S) : Mean = {statistics.mean(ratios):.2f}x | Median = {statistics.median(ratios):.2f}x | SD = {statistics.stdev(ratios):.2f}x")
print(f"Diff (F-S)  : Mean = {statistics.mean(diffs):.3f}s | Median = {statistics.median(diffs):.3f}s | SD = {statistics.stdev(diffs):.3f}s")
print(f"RTT p50     : Mean = {statistics.mean(rtt_p50s):.2f} ms")
print(f"Prep p50    : Mean = {statistics.mean(prep_p50s):.3f} ms")
