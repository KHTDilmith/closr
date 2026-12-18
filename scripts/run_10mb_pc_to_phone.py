import subprocess, time, json, statistics, re

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PHONE_IP = "10.95.38.184"
PORT_PHONE = "61735"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
SRC_10MB = r"benchmark_assets\bench_10MB.dat"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def cleanup():
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("killall -9 benchmark_receiver benchmark_sender 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null")
    time.sleep(0.8)

results = []

print("Running 10 MB Single File PC -> Phone (10 Runs) on Hotspot...", flush=True)

for i in range(1, 11):
    cleanup()
    run_adb(f"/data/local/tmp/benchmark_receiver {PORT_PHONE} > /data/local/tmp/bench_recv.log 2>&1 &")
    time.sleep(1.2)

    t0 = time.time()
    sender_proc = subprocess.run(
        [r"target\release\benchmark_sender.exe", f"{PHONE_IP}:{PORT_PHONE}", PHONE_FP, SRC_10MB],
        capture_output=True,
        text=True
    )
    t1 = time.time()
    wall = t1 - t0

    mbps_m = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", sender_proc.stdout)
    speed = float(mbps_m.group(1)) if mbps_m else (10.0 / wall if wall > 0 else 0.0)

    results.append({"run": i, "wall_sec": wall, "speed_mbs": speed})
    print(f"  Run {i:2}/10: Duration = {wall:.3f}s | Speed = {speed:.2f} MB/s", flush=True)
    time.sleep(1.5)

speeds = [r["speed_mbs"] for r in results]
durations = [r["wall_sec"] for r in results]

def stats(vals):
    s = sorted(vals)
    mean = statistics.mean(s)
    med = statistics.median(s)
    std = statistics.stdev(s) if len(s) > 1 else 0
    cv = (std / mean) * 100 if mean > 0 else 0
    return {"median": med, "mean": mean, "min": min(s), "max": max(s), "std": std, "cv": cv}

summary = {
    "runs": results,
    "speed_stats": stats(speeds),
    "duration_stats": stats(durations)
}

with open("hotspot_10mb_pc_to_phone.json", "w") as f:
    json.dump(summary, f, indent=2)

print("\n--- 10 MB PC -> PHONE BASELINE SUMMARY ---", flush=True)
print(f"Speed:    Median={summary['speed_stats']['median']:.2f} MB/s | Mean={summary['speed_stats']['mean']:.2f} MB/s | Min={summary['speed_stats']['min']:.2f} | Max={summary['speed_stats']['max']:.2f} | Std={summary['speed_stats']['std']:.2f} | CV={summary['speed_stats']['cv']:.1f}%")
print(f"Duration: Median={summary['duration_stats']['median']:.3f}s | Mean={summary['duration_stats']['mean']:.3f}s | Min={summary['duration_stats']['min']:.3f} | Max={summary['duration_stats']['max']:.3f} | Std={summary['duration_stats']['std']:.3f} | CV={summary['duration_stats']['cv']:.1f}%")
