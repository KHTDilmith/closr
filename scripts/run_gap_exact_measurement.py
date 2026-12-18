import subprocess, time, re, json, statistics, os

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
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
    run_adb("killall -9 benchmark_receiver benchmark_sender 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null")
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

print("=== RUNNING EXACT GAP MEASUREMENT ON HOTSPOT (10 RUNS OF 50-FILE FOLDER) ===", flush=True)

all_file_records = []
run_summaries = []

for run_idx in range(1, 11):
    cleanup()
    run_adb("rm -rf /sdcard/Download/BesideBench/Received; mkdir -p /sdcard/Download/BesideBench/Received")
    run_adb(f"/data/local/tmp/benchmark_receiver {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    wifi_pre = get_wifi()
    t_start = time.time()
    sender_proc = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, WIN_FOLDER],
        capture_output=True,
        text=True
    )
    t_end = time.time()
    wall_duration = t_end - t_start
    wifi_post = get_wifi()

    # Pull receiver log
    recv_log = run_adb("cat /data/local/tmp/bench_recv.log")

    # Parse exact breakdown lines
    # [GAP_EXACT_BREAKDOWN] file_idx: 1, turnaround_ms: 6.230, part_create_ms: 8.450, payload_ms: 12.100, wait_complete_ms: 15.200, disk_finalize_ms: 38.400, ack_ms: 0.350
    breakdown_matches = re.findall(
        r"\[GAP_EXACT_BREAKDOWN\]\s+file_idx:\s*(\d+),\s*turnaround_ms:\s*([\d\.]+),\s*part_create_ms:\s*([\d\.]+),\s*payload_ms:\s*([\d\.]+),\s*wait_complete_ms:\s*([\d\.]+),\s*disk_finalize_ms:\s*([\d\.]+),\s*ack_ms:\s*([\d\.]+)",
        recv_log
    )
    # Parse substeps: [DISK_PART_FLUSH_FSYNC] hash_ms: 1.200, fsync1_ms: 6.500
    flush_matches = re.findall(r"\[DISK_PART_FLUSH_FSYNC\]\s+hash_ms:\s*([\d\.]+),\s*fsync1_ms:\s*([\d\.]+)", recv_log)
    # Parse substeps: [DISK_FINALIZE_SUBSTEPS] open_dest_ms: 8.200, copy_ms: 7.100, fsync2_ms: 3.200, unlink_ms: 5.100
    dest_matches = re.findall(r"\[DISK_FINALIZE_SUBSTEPS\]\s+open_dest_ms:\s*([\d\.]+),\s*copy_ms:\s*([\d\.]+),\s*fsync2_ms:\s*([\d\.]+),\s*unlink_ms:\s*([\d\.]+)", recv_log)

    # Sender timings
    s_rtt_matches = re.findall(r"\[GAP_SENDER_ROUNDTRIP\]\s+file_idx:\s*(\d+),\s*complete_to_ack_ms:\s*([\d\.]+),\s*flush_to_complete_ms:\s*([\d\.]+)", sender_proc.stdout)
    s_prep_matches = re.findall(r"\[GAP_SENDER_PREP\]\s+file_idx:\s*(\d+),\s*sender_prep_ms:\s*([\d\.]+)", sender_proc.stdout)

    print(f"Run {run_idx:2}/10: Wall = {wall_duration:.3f}s | Files parsed = {len(breakdown_matches)}/50", flush=True)

    for i, m in enumerate(breakdown_matches):
        f_idx = int(m[0])
        turnaround = float(m[1])
        part_create = float(m[2])
        payload = float(m[3])
        wait_complete = float(m[4])
        disk_finalize = float(m[5])
        ack = float(m[6])

        # Substeps if available
        h_ms = float(flush_matches[i][0]) if i < len(flush_matches) else 0.0
        fsync1_ms = float(flush_matches[i][1]) if i < len(flush_matches) else 0.0
        open_d_ms = float(dest_matches[i][0]) if i < len(dest_matches) else 0.0
        copy_ms = float(dest_matches[i][1]) if i < len(dest_matches) else 0.0
        fsync2_ms = float(dest_matches[i][2]) if i < len(dest_matches) else 0.0
        unlink_ms = float(dest_matches[i][3]) if i < len(dest_matches) else 0.0

        cycle_sum = turnaround + part_create + payload + wait_complete + disk_finalize + ack

        all_file_records.append({
            "run": run_idx,
            "file_idx": f_idx,
            "turnaround_ms": turnaround,
            "part_create_ms": part_create,
            "payload_ms": payload,
            "wait_complete_ms": wait_complete,
            "disk_finalize_ms": disk_finalize,
            "ack_ms": ack,
            "cycle_sum_ms": cycle_sum,
            "hash_ms": h_ms,
            "fsync1_ms": fsync1_ms,
            "open_dest_ms": open_d_ms,
            "copy_ms": copy_ms,
            "fsync2_ms": fsync2_ms,
            "unlink_ms": unlink_ms
        })

    run_summaries.append({
        "run": run_idx,
        "wall_sec": wall_duration,
        "wifi_pre": wifi_pre,
        "wifi_post": wifi_post
    })
    time.sleep(1.0)

# Write full CSV
with open("gap_exact_per_file.csv", "w", encoding="utf-8") as f:
    f.write("run,file_idx,turnaround_ms,part_create_ms,payload_ms,wait_complete_ms,disk_finalize_ms,ack_ms,cycle_sum_ms,hash_ms,fsync1_ms,open_dest_ms,copy_ms,fsync2_ms,unlink_ms\n")
    for r in all_file_records:
        f.write(f"{r['run']},{r['file_idx']},{r['turnaround_ms']:.3f},{r['part_create_ms']:.3f},{r['payload_ms']:.3f},{r['wait_complete_ms']:.3f},{r['disk_finalize_ms']:.3f},{r['ack_ms']:.3f},{r['cycle_sum_ms']:.3f},{r['hash_ms']:.3f},{r['fsync1_ms']:.3f},{r['open_dest_ms']:.3f},{r['copy_ms']:.3f},{r['fsync2_ms']:.3f},{r['unlink_ms']:.3f}\n")

# Compute Statistics across all 500 files
def stats(vals):
    s = sorted(vals)
    n = len(s)
    mean = statistics.mean(s)
    med = statistics.median(s)
    p90 = s[int(n * 0.90)]
    p99 = s[int(n * 0.99)]
    std = statistics.stdev(s) if n > 1 else 0.0
    return {"median": med, "mean": mean, "p90": p90, "p99": p99, "std": std}

print("\n=== AGGREGATE STATS (N = {} files across 10 runs) ===".format(len(all_file_records)), flush=True)
metrics = [
    "turnaround_ms", "part_create_ms", "payload_ms", "wait_complete_ms",
    "disk_finalize_ms", "ack_ms", "cycle_sum_ms",
    "hash_ms", "fsync1_ms", "open_dest_ms", "copy_ms", "fsync2_ms", "unlink_ms"
]

report_dict = {}
for m in metrics:
    vals = [r[m] for r in all_file_records]
    st = stats(vals)
    report_dict[m] = st
    print(f"{m:20}: p50={st['median']:6.2f} ms | mean={st['mean']:6.2f} ms | p90={st['p90']:6.2f} ms | p99={st['p99']:6.2f} ms | std={st['std']:6.2f} ms", flush=True)

with open("gap_exact_stats.json", "w") as f:
    json.dump({"metrics": report_dict, "runs": run_summaries}, f, indent=2)

print("\nSaved gap_exact_per_file.csv and gap_exact_stats.json successfully!", flush=True)
