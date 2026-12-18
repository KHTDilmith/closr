import subprocess
import time
import re
import json
import os
import math
import sys
import threading
import hashlib

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
DEVICE_SERIAL = "7ad000dc"
IPERF_WINDOWS = r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
PC_IP = "192.168.1.20"
PHONE_IP = "192.168.1.21"
PORT = "61734"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_FP = "b1e179399fddd9644eca9d5d755a3fc2c29975252635ea2e5962f663c0b27583"
BENCH_PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"

WINDOWS_SENDER = r"target\release\benchmark_sender.exe"
ASSETS_10MB_WIN = r"benchmark_assets\bench_10MB.dat"
ASSETS_FOLDER_WIN = r"benchmark_assets\bench_small_folder"

PHONE_SENDER = "/data/local/tmp/benchmark_sender"
PHONE_10MB = "/sdcard/Download/BesideBench/bench_10MB.dat"
PHONE_FOLDER = "/sdcard/Download/BesideBench/bench_small_folder"
PHONE_CONFIG = "/data/local/tmp/bench_config"

EXPECTED_SHA256_10MB = "aecf3c2ab8aca74852bca07b54136cecb3fdafdc35540068ed952c0b89538e0d"
IDLE_DRIFT_RX_BPS = 1415.78  # ~1.42 KB/s
IDLE_DRIFT_TX_BPS = 1543.45  # ~1.54 KB/s

WINDOWS_DOWNLOADS_BESIDE = os.path.join(os.environ["USERPROFILE"], "Downloads", "Beside")

stop_tap_flag = False

def autotap_worker():
    while not stop_tap_flag:
        subprocess.run([ADB, "-s", DEVICE_SERIAL, "shell", "input tap 730 1688"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.3)

def run_adb(cmd: str, timeout: float = 30.0) -> str:
    try:
        res = subprocess.run([ADB, "-s", DEVICE_SERIAL, "shell", cmd], capture_output=True, text=True, timeout=timeout)
        return res.stdout.strip()
    except subprocess.TimeoutExpired:
        print(f"[ADB] Command timed out: {cmd}")
        return ""

def ensure_wifi_connected():
    for attempt in range(5):
        out = run_adb("ip addr show wlan0")
        if "inet 192.168.1." in out and "state UP" in out:
            return True
        print(f"[WIFI] Phone Wi-Fi down. Attempting reconnection (attempt {attempt+1})...")
        run_adb("am start -a android.settings.WIFI_SETTINGS")
        time.sleep(2.0)
        run_adb("input tap 275 796")
        time.sleep(4.0)
        run_adb("am start -n com.beside.app/.MainActivity")
        time.sleep(2.0)
    return False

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
        return int(parts[1]), int(parts[9])
    return 0, 0

def cleanup_iperf():
    subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run_adb("pkill -9 iperf3")
    time.sleep(1.0)

def run_iperf_test(direction: str) -> float:
    ensure_wifi_connected()
    cleanup_iperf()
    server_proc = subprocess.Popen([IPERF_WINDOWS, "-s", "-p", "5201", "-1"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1.5)
    
    if direction == "phone_to_pc":
        cmd = f"/system/bin/iperf3 -c {PC_IP} -p 5201 -t 10"
    else:
        cmd = f"/system/bin/iperf3 -c {PC_IP} -p 5201 -R -t 10"
    
    out = run_adb(cmd, timeout=20.0)
    try:
        server_proc.wait(timeout=3.0)
    except Exception:
        server_proc.kill()
    
    cleanup_iperf()
    
    m = re.findall(r"([\d\.]+)\s+Mbits/sec", out)
    if m:
        rate = float(m[-1])
        return rate
    return 0.0

def stats(values):
    if not values:
        return {}
    n = len(values)
    mean_val = sum(values) / n
    sorted_v = sorted(values)
    median_val = sorted_v[n // 2] if n % 2 != 0 else (sorted_v[n // 2 - 1] + sorted_v[n // 2]) / 2.0
    variance = sum((x - mean_val) ** 2 for x in values) / (n - 1) if n > 1 else 0.0
    stddev = math.sqrt(variance)
    cv = (stddev / mean_val * 100.0) if mean_val > 0 else 0.0
    return {
        "min": min(values),
        "max": max(values),
        "median": median_val,
        "mean": mean_val,
        "stddev": stddev,
        "cv_pct": cv,
    }

def verify_windows_file_sha256(expected_hash: str):
    time.sleep(0.5)
    files = [os.path.join(WINDOWS_DOWNLOADS_BESIDE, f) for f in os.listdir(WINDOWS_DOWNLOADS_BESIDE) if f.startswith("bench_10MB")]
    if not files:
        return False, "No file found"
    files.sort(key=lambda x: os.path.getmtime(x), reverse=True)
    latest = files[0]
    h = hashlib.sha256()
    with open(latest, "rb") as f:
        while chunk := f.read(1048576):
            h.update(chunk)
    actual_hash = h.hexdigest().lower()
    return (actual_hash == expected_hash.lower()), actual_hash

def count_windows_folder_files():
    folders = [os.path.join(WINDOWS_DOWNLOADS_BESIDE, f) for f in os.listdir(WINDOWS_DOWNLOADS_BESIDE) if f.startswith("bench_small_folder") and os.path.isdir(os.path.join(WINDOWS_DOWNLOADS_BESIDE, f))]
    if not folders:
        return 0
    folders.sort(key=lambda x: os.path.getmtime(x), reverse=True)
    latest = folders[0]
    dat_files = [f for f in os.listdir(latest) if f.endswith(".dat")]
    return len(dat_files)

def run_phone_to_pc_single(is_folder: bool, run_idx: int):
    ensure_wifi_connected()
    target_path = PHONE_FOLDER if is_folder else PHONE_10MB
    bat_before = get_battery_info()
    rx_before, tx_before = get_wlan0_bytes()

    cmd = f"{PHONE_SENDER} {PC_IP}:{PORT} {PC_FP} {target_path} {PHONE_CONFIG} 'Phone Bench'"
    res = subprocess.run([ADB, "-s", DEVICE_SERIAL, "shell", cmd], capture_output=True, text=True, timeout=120.0)
    
    rx_after, tx_after = get_wlan0_bytes()
    bat_after = get_battery_info()
    stdout = res.stdout

    if res.returncode != 0:
        print(f"[Phone->PC Run {run_idx}] FAILED: {res.stderr}")
        return None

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

    delta_tx = tx_after - tx_before
    delta_rx = rx_after - rx_before
    net_tx = max(0, delta_tx - int(total_sec * IDLE_DRIFT_TX_BPS))

    integrity_ok = False
    if not is_folder:
        integrity_ok, file_hash = verify_windows_file_sha256(EXPECTED_SHA256_10MB)
    else:
        cnt = count_windows_folder_files()
        integrity_ok = (cnt == 50)

    record = {
        "run": run_idx,
        "bytes": transferred_bytes,
        "stream_sec": stream_sec,
        "stream_mbs": stream_mbs,
        "stream_mbps": stream_mbps,
        "total_sec": total_sec,
        "total_mbs": total_mbs,
        "delta_tx": delta_tx,
        "net_tx": net_tx,
        "delta_rx": delta_rx,
        "bat_temp": bat_after["temp_c"],
        "bat_level": bat_after["level"],
        "integrity": integrity_ok,
    }
    print(f"[Phone->PC Run {run_idx}] Stream: {stream_sec:.2f}s ({stream_mbs:.3f} MB/s), Total: {total_sec:.2f}s ({total_mbs:.3f} MB/s), wlan0 TX: {delta_tx}B, Integrity: {integrity_ok}", flush=True)
    return record

def run_pc_to_phone_single(is_folder: bool, run_idx: int):
    ensure_wifi_connected()
    global stop_tap_flag
    stop_tap_flag = False
    tap_thread = threading.Thread(target=autotap_worker, daemon=True)
    tap_thread.start()

    target_path = ASSETS_FOLDER_WIN if is_folder else ASSETS_10MB_WIN
    bat_before = get_battery_info()
    rx_before, tx_before = get_wlan0_bytes()

    res = subprocess.run([WINDOWS_SENDER, f"{PHONE_IP}:{PORT}", PHONE_FP, target_path], capture_output=True, text=True, timeout=120.0)
    stop_tap_flag = True
    tap_thread.join(timeout=1.0)

    rx_after, tx_after = get_wlan0_bytes()
    bat_after = get_battery_info()
    stdout = res.stdout

    if res.returncode != 0:
        print(f"[PC->Phone Run {run_idx}] FAILED: {res.stderr}")
        return None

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

    delta_rx = rx_after - rx_before
    delta_tx = tx_after - tx_before
    net_rx = max(0, delta_rx - int(total_sec * IDLE_DRIFT_RX_BPS))

    integrity_ok = False
    if not is_folder:
        files_out = run_adb("ls -t /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_10MB*.dat 2>/dev/null | head -n 1")
        latest_file = files_out.strip()
        if latest_file:
            sha_out = run_adb(f"sha256sum '{latest_file}'")
            phone_sha = sha_out.split()[0] if sha_out else ""
            integrity_ok = (phone_sha == EXPECTED_SHA256_10MB)
    else:
        count_out = run_adb("ls /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_small_folder*/*.dat 2>/dev/null | wc -l")
        cnt = int(count_out.strip()) if count_out.strip().isdigit() else 0
        integrity_ok = (cnt % 50 == 0 and cnt > 0)

    record = {
        "run": run_idx,
        "bytes": transferred_bytes,
        "stream_sec": stream_sec,
        "stream_mbs": stream_mbs,
        "stream_mbps": stream_mbps,
        "total_sec": total_sec,
        "total_mbs": total_mbs,
        "delta_rx": delta_rx,
        "net_rx": net_rx,
        "delta_tx": delta_tx,
        "bat_temp": bat_after["temp_c"],
        "bat_level": bat_after["level"],
        "integrity": integrity_ok,
    }
    print(f"[PC->Phone Run {run_idx}] Stream: {stream_sec:.2f}s ({stream_mbs:.3f} MB/s), Total: {total_sec:.2f}s ({total_mbs:.3f} MB/s), wlan0 RX: {delta_rx}B, Integrity: {integrity_ok}", flush=True)
    return record

def main():
    print("=================================================================")
    print("STRICT MODE BENCHMARK SUITE: PHYSICAL REDMI NOTE 11 (SM6225)")
    print("=================================================================", flush=True)

    results = {}
    
    # 1. Load initial 5 PC -> Phone runs
    with open("final_pc_to_phone_benchmarks.json", "r") as f:
        existing = json.load(f)
    
    pc_to_phone_10mb = existing.get("10mb", [])[:5]
    pc_to_phone_folder = existing.get("folder", [])[:5]

    phone_to_pc_10mb = []
    phone_to_pc_folder = []
    iperf_phone_to_pc = []
    iperf_pc_to_phone = []

    # We will do 5 interleaved rounds
    # In each round:
    # 1. iperf3 Phone -> PC (uplink 10s)
    # 2. iperf3 PC -> Phone (downlink 10s)
    # 3. 1 PC -> Phone 10MB run (extending runs 6-10)
    # 4. 1 PC -> Phone Folder run (extending runs 6-10)
    # 5. 2 Phone -> PC 10MB runs (completing 10 total)
    # 6. 2 Phone -> PC Folder runs (completing 10 total)
    
    print("\nStarting 5 Interleaved Benchmark Cycles...", flush=True)

    for cycle in range(1, 6):
        print(f"\n==================================================", flush=True)
        print(f"CYCLE {cycle}/5: INTERLEAVED RAW IPERF3 & BESIDE RUNS", flush=True)
        print(f"==================================================", flush=True)

        # 1. iperf3 Phone -> PC
        print(f"[Cycle {cycle}] Measuring raw Wi-Fi Phone -> PC ceiling (10s)...", flush=True)
        up_mbps = run_iperf_test("phone_to_pc")
        iperf_phone_to_pc.append(up_mbps)
        print(f"  Phone -> PC iperf3: {up_mbps:.2f} Mbps ({up_mbps/8.0:.3f} MB/s)", flush=True)
        time.sleep(3.0)

        # 2. iperf3 PC -> Phone
        print(f"[Cycle {cycle}] Measuring raw Wi-Fi PC -> Phone ceiling (10s)...", flush=True)
        down_mbps = run_iperf_test("pc_to_phone")
        iperf_pc_to_phone.append(down_mbps)
        print(f"  PC -> Phone iperf3: {down_mbps:.2f} Mbps ({down_mbps/8.0:.3f} MB/s)", flush=True)
        time.sleep(3.0)

        # 3. PC -> Phone 10MB (Runs 6, 7, 8, 9, 10)
        pc_run_idx = 5 + cycle
        print(f"[Cycle {cycle}] PC -> Phone 10MB (Run {pc_run_idx}/10)...", flush=True)
        r = run_pc_to_phone_single(is_folder=False, run_idx=pc_run_idx)
        if r: pc_to_phone_10mb.append(r)
        time.sleep(3.0)

        # 4. PC -> Phone Folder (Runs 6, 7, 8, 9, 10)
        print(f"[Cycle {cycle}] PC -> Phone Folder (Run {pc_run_idx}/10)...", flush=True)
        r = run_pc_to_phone_single(is_folder=True, run_idx=pc_run_idx)
        if r: pc_to_phone_folder.append(r)
        time.sleep(3.0)

        # 5. Phone -> PC 10MB (2 runs per cycle -> 10 total)
        for sub in range(1, 3):
            ph_run_idx = (cycle - 1) * 2 + sub
            print(f"[Cycle {cycle}] Phone -> PC 10MB (Run {ph_run_idx}/10)...", flush=True)
            r = run_phone_to_pc_single(is_folder=False, run_idx=ph_run_idx)
            if r: phone_to_pc_10mb.append(r)
            time.sleep(3.0)

        # 6. Phone -> PC Folder (2 runs per cycle -> 10 total)
        for sub in range(1, 3):
            ph_run_idx = (cycle - 1) * 2 + sub
            print(f"[Cycle {cycle}] Phone -> PC Folder (Run {ph_run_idx}/10)...", flush=True)
            r = run_phone_to_pc_single(is_folder=True, run_idx=ph_run_idx)
            if r: phone_to_pc_folder.append(r)
            time.sleep(3.0)

    results = {
        "iperf3": {
            "phone_to_pc_mbps": iperf_phone_to_pc,
            "phone_to_pc_stats": stats(iperf_phone_to_pc),
            "pc_to_phone_mbps": iperf_pc_to_phone,
            "pc_to_phone_stats": stats(iperf_pc_to_phone),
        },
        "pc_to_phone": {
            "10mb": pc_to_phone_10mb,
            "folder": pc_to_phone_folder,
        },
        "phone_to_pc": {
            "10mb": phone_to_pc_10mb,
            "folder": phone_to_pc_folder,
        }
    }

    with open("strict_mode_baseline_benchmarks.json", "w") as f:
        json.dump(results, f, indent=2)

    print("\n==================================================", flush=True)
    print("ALL 5 INTERLEAVED CYCLES COMPLETED!", flush=True)
    print("Saved dataset to strict_mode_baseline_benchmarks.json", flush=True)
    print("==================================================", flush=True)

if __name__ == "__main__":
    main()
