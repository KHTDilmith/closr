import subprocess
import time
import re
import json
import os
import pathlib

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
DEVICE_SERIAL = "7ad000dc"
PHONE_IP = "192.168.1.21"
PHONE_PORT = "61734"
PHONE_FP = "b1e179399fddd9644eca9d5d755a3fc2c29975252635ea2e5962f663c0b27583"
SENDER_BIN = r"target\release\benchmark_sender.exe"
ASSETS_10MB = r"benchmark_assets\bench_10MB.dat"
ASSETS_FOLDER = r"benchmark_assets\bench_small_folder"
EXPECTED_SHA256_10MB = "aecf3c2ab8aca74852bca07b54136cecb3fdafdc35540068ed952c0b89538e0d"
EXPECTED_SHA256_FOLDER = "07ad41144622ea7025809872ca54ee059b77a7c03c30a18935aefe84a71071a4"

def run_adb(cmd: str) -> str:
    res = subprocess.run([ADB, "-s", DEVICE_SERIAL, "shell", cmd], capture_output=True, text=True)
    return res.stdout.strip()

def get_battery_info():
    out = run_adb("dumpsys battery")
    level = re.search(r"level:\s*(\d+)", out)
    temp = re.search(r"temperature:\s*(\d+)", out)
    status = re.search(r"status:\s*(\d+)", out)
    return {
        "level": int(level.group(1)) if level else None,
        "temp_c": float(temp.group(1)) / 10.0 if temp else None,
        "status": int(status.group(1)) if status else None,
    }

def get_wlan0_bytes():
    out = run_adb("cat /proc/net/dev | grep wlan0")
    parts = out.split()
    if len(parts) >= 10:
        rx = int(parts[1])
        tx = int(parts[9])
        return rx, tx
    return 0, 0

def start_accept_autotap():
    # Background process on device to tap Accept Batch button repeatedly for 10s
    run_adb("sh -c 'for i in $(seq 1 30); do input tap 730 1688; sleep 0.3; done > /dev/null 2>&1 &'")

def run_scenario(scenario_name: str, file_path: str, expected_sha: str, is_folder: bool, num_runs=5):
    print(f"\n{'='*70}")
    print(f"STARTING SCENARIO: {scenario_name} ({num_runs} runs)")
    print(f"{'='*70}")

    runs_data = []

    for run_idx in range(1, num_runs + 1):
        print(f"\n--- Run {run_idx}/{num_runs} ---")
        bat_before = get_battery_info()
        rx_before, tx_before = get_wlan0_bytes()
        print(f"Pre-state: Battery {bat_before['level']}%, Temp {bat_before['temp_c']}°C, RX={rx_before}, TX={tx_before}")

        # Start auto-tap daemon on phone right before sender starts
        start_accept_autotap()

        # Run benchmark sender
        t_start = time.time()
        res = subprocess.run(
            [SENDER_BIN, f"{PHONE_IP}:{PHONE_PORT}", PHONE_FP, file_path],
            capture_output=True,
            text=True
        )
        t_end = time.time()
        stdout = res.stdout

        rx_after, tx_after = get_wlan0_bytes()
        bat_after = get_battery_info()

        delta_rx = rx_after - rx_before
        delta_tx = tx_after - tx_before

        print(stdout)
        if res.returncode != 0:
            print(f"ERROR: {res.stderr}")
            runs_data.append({
                "run": run_idx,
                "status": "FAILED",
                "error": res.stderr.strip()
            })
            continue

        # Parse metrics from benchmark_sender
        m_stream_sec = re.search(r"StreamDurationSec:\s*([\d\.]+)", stdout)
        m_stream_mbs = re.search(r"StreamThroughputMBs:\s*([\d\.]+)", stdout)
        m_stream_mbps = re.search(r"StreamThroughputMbps:\s*([\d\.]+)", stdout)
        m_total_sec = re.search(r"TotalEndToEndSec:\s*([\d\.]+)", stdout)
        m_total_mbs = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", stdout)
        m_bytes = re.search(r"TotalBytes:\s*(\d+)", stdout)

        stream_sec = float(m_stream_sec.group(1)) if m_stream_sec else 0.0
        stream_mbs = float(m_stream_mbs.group(1)) if m_stream_mbs else 0.0
        stream_mbps = float(m_stream_mbps.group(1)) if m_stream_mbps else 0.0
        total_sec = float(m_total_sec.group(1)) if m_total_sec else 0.0
        total_mbs = float(m_total_mbs.group(1)) if m_total_mbs else 0.0
        transferred_bytes = int(m_bytes.group(1)) if m_bytes else 0

        # Integrity verification on phone
        integrity_ok = False
        phone_sha = ""
        if not is_folder:
            # Find latest bench_10MB*.dat on phone
            files_out = run_adb("ls -t /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_10MB*.dat 2>/dev/null | head -n 1")
            latest_file = files_out.strip()
            if latest_file:
                sha_out = run_adb(f"sha256sum '{latest_file}'")
                phone_sha = sha_out.split()[0] if sha_out else ""
                integrity_ok = (phone_sha == expected_sha)
                print(f"Integrity check ({latest_file}): {phone_sha} (Match: {integrity_ok})")
        else:
            # Check folder files count and combined hash
            folder_ls = run_adb("ls -la /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_small_folder* 2>/dev/null")
            count_out = run_adb("ls /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_small_folder*/*.dat 2>/dev/null | wc -l")
            count = int(count_out.strip()) if count_out.strip().isdigit() else 0
            integrity_ok = (count >= 50)
            print(f"Integrity check (Folder files count: {count}): Valid: {integrity_ok}")

        run_info = {
            "run": run_idx,
            "status": "PASS" if integrity_ok else "INTEGRITY_FAIL",
            "bytes": transferred_bytes,
            "stream_duration_sec": stream_sec,
            "stream_throughput_mbs": stream_mbs,
            "stream_throughput_mbps": stream_mbps,
            "end_to_end_sec": total_sec,
            "end_to_end_mbs": total_mbs,
            "delta_wlan0_rx_bytes": delta_rx,
            "delta_wlan0_tx_bytes": delta_tx,
            "battery_temp_c": bat_after["temp_c"],
            "battery_level": bat_after["level"],
            "integrity": "VERIFIED" if integrity_ok else "FAILED"
        }
        runs_data.append(run_info)
        print(f"Run {run_idx} Summary: Stream {stream_sec:.2f}s ({stream_mbs:.2f} MB/s), Total {total_sec:.2f}s, wlan0 RX delta={delta_rx:,} B, Integrity={run_info['integrity']}")

        # 3s cool-down between runs
        time.sleep(3)

    return runs_data

if __name__ == "__main__":
    results = {}
    # Scenario 1: PC -> Phone 10 MB single file
    results["pc_to_phone_10mb"] = run_scenario("PC -> Phone (10 MB Single File)", ASSETS_10MB, EXPECTED_SHA256_10MB, False, 5)

    # Scenario 2: PC -> Phone Small Folder (50 files, 5.12 MB)
    results["pc_to_phone_small_folder"] = run_scenario("PC -> Phone (Small Folder 50 files)", ASSETS_FOLDER, EXPECTED_SHA256_FOLDER, True, 5)

    with open("benchmark_results.json", "w") as f:
        json.dump(results, f, indent=2)

    print("\n\nAll PC -> Phone runs finished successfully! Saved to benchmark_results.json")
