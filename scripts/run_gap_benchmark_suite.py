import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PC_IP = "10.95.38.185"
PHONE_IP = "10.95.38.184"
PORT_WIN = "61734"
PORT_PHONE = "61735"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
PHONE_CONFIG = "/data/local/tmp/bench_config"
PHONE_FOLDER = "/sdcard/Download/BesideBench/bench_small_folder"
WIN_FOLDER = r"benchmark_assets\bench_small_folder"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "beside-cli.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("pkill -9 benchmark_receiver; pkill -9 benchmark_sender")
    time.sleep(1.0)

def get_wifi_conditions():
    # PC netsh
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

def parse_gap_data(sender_stdout: str, receiver_stdout: str):
    s_rtt_matches = re.findall(r"\[GAP_SENDER_ROUNDTRIP\]\s+file_idx:\s*(\d+),\s*complete_to_ack_ms:\s*([\d\.]+),\s*flush_to_complete_ms:\s*([\d\.]+)", sender_stdout)
    s_prep_matches = re.findall(r"\[GAP_SENDER_PREP\]\s+file_idx:\s*(\d+),\s*sender_prep_ms:\s*([\d\.]+)", sender_stdout)
    r_proc_matches = re.findall(r"\[GAP_RECEIVER_PROC\]\s+file_idx:\s*(\d+),\s*recv_proc_ms:\s*([\d\.]+)", receiver_stdout)

    roundtrips = {int(idx): float(ms) for idx, ms, _ in s_rtt_matches}
    preps = {int(idx): float(ms) for idx, ms in s_prep_matches}
    recv_procs = {int(idx): float(ms) for idx, ms in r_proc_matches}

    file_indices = sorted(roundtrips.keys())
    gaps, rtts, r_procs, s_preps = [], [], [], []

    for idx in file_indices:
        c_to_a = roundtrips[idx]
        r_p = recv_procs.get(idx, 0.0)
        s_p = preps.get(idx, 0.0)
        net_rtt = max(0.0, c_to_a - r_p)
        total_gap = c_to_a + s_p

        gaps.append(total_gap)
        rtts.append(net_rtt)
        r_procs.append(r_p)
        s_preps.append(s_p)

    m_tot = re.search(r"TotalEndToEndSec:\s*([\d\.]+)", sender_stdout)
    tot_sec = float(m_tot.group(1)) if m_tot else (sum(gaps)/1000.0)

    return {
        "num_files": len(file_indices),
        "total_sec": tot_sec,
        "total_gap_sec": sum(gaps) / 1000.0,
        "gap_pct_of_total": (sum(gaps) / 1000.0 / tot_sec * 100.0) if tot_sec > 0 else 0,
        "median_gap_ms": statistics.median(gaps) if gaps else 0,
        "mean_gap_ms": statistics.mean(gaps) if gaps else 0,
        "median_net_rtt_ms": statistics.median(rtts) if rtts else 0,
        "mean_net_rtt_ms": statistics.mean(rtts) if rtts else 0,
        "median_recv_proc_ms": statistics.median(r_procs) if r_procs else 0,
        "mean_recv_proc_ms": statistics.mean(r_procs) if r_procs else 0,
        "median_sender_prep_ms": statistics.median(s_preps) if s_preps else 0,
        "mean_sender_prep_ms": statistics.mean(s_preps) if s_preps else 0,
    }

print("=================================================================")
print("PER-FILE GAP BREAKDOWN BENCHMARK (50 FILES, 10 RUNS PER DIRECTION)")
print("=================================================================\n")

# --- PART A: PHONE -> PC (10 RUNS) ---
print(">>> Running Part A: Phone -> PC (10 Runs) ...")
phone_to_pc_results = []
for run_idx in range(1, 11):
    cleanup()
    cond_before = get_wifi_conditions()
    t_start = (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))

    recv_proc = subprocess.Popen([r"target\release\beside-cli.exe", PORT_WIN], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(1.2)

    cmd = f"/data/local/tmp/benchmark_sender {PC_IP}:{PORT_WIN} {PC_FP} {PHONE_FOLDER} {PHONE_CONFIG} 'Phone Bench'"
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    
    recv_proc.terminate()
    recv_out, _ = recv_proc.communicate()
    cond_after = get_wifi_conditions()

    metrics = parse_gap_data(res.stdout, recv_out)
    metrics["run"] = run_idx
    metrics["t_start"] = t_start
    metrics["cond_before"] = cond_before
    metrics["cond_after"] = cond_after
    phone_to_pc_results.append(metrics)
    print(f"  Run {run_idx:2}/10: Total: {metrics['total_sec']:.2f}s | Gap: {metrics['total_gap_sec']:.2f}s ({metrics['gap_pct_of_total']:.1f}%) | Med Gap: {metrics['median_gap_ms']:.1f}ms (RTT: {metrics['median_net_rtt_ms']:.1f}ms, RecvProc: {metrics['median_recv_proc_ms']:.1f}ms, SendPrep: {metrics['median_sender_prep_ms']:.1f}ms)", flush=True)
    time.sleep(2.0)

# --- PART B: PC -> PHONE (10 RUNS) ---
print("\n>>> Running Part B: PC -> Phone (10 Runs) ...")
pc_to_phone_results = []
for run_idx in range(1, 11):
    cleanup()
    cond_before = get_wifi_conditions()
    t_start = (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))

    run_adb(f"/data/local/tmp/benchmark_receiver {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    pc_sender = subprocess.run([r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, WIN_FOLDER], capture_output=True, text=True)
    
    time.sleep(0.5)
    run_adb("pkill -9 benchmark_receiver")
    phone_recv_out = run_adb("cat /data/local/tmp/bench_recv.log")
    cond_after = get_wifi_conditions()

    metrics = parse_gap_data(pc_sender.stdout, phone_recv_out)
    metrics["run"] = run_idx
    metrics["t_start"] = t_start
    metrics["cond_before"] = cond_before
    metrics["cond_after"] = cond_after
    pc_to_phone_results.append(metrics)
    print(f"  Run {run_idx:2}/10: Total: {metrics['total_sec']:.2f}s | Gap: {metrics['total_gap_sec']:.2f}s ({metrics['gap_pct_of_total']:.1f}%) | Med Gap: {metrics['median_gap_ms']:.1f}ms (RTT: {metrics['median_net_rtt_ms']:.1f}ms, RecvProc: {metrics['median_recv_proc_ms']:.1f}ms, SendPrep: {metrics['median_sender_prep_ms']:.1f}ms)", flush=True)
    time.sleep(2.0)

final_data = {
    "phone_to_pc": phone_to_pc_results,
    "pc_to_phone": pc_to_phone_results,
}
with open("gap_breakdown_results.json", "w") as f:
    json.dump(final_data, f, indent=2)

print("\nSaved complete gap benchmark dataset to gap_breakdown_results.json!")
