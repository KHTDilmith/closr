import subprocess
import time
import re
import json
import threading
import sys

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
DEVICE_SERIAL = "7ad000dc"
PHONE_IP = "192.168.1.21"
PHONE_PORT = "61734"
PHONE_FP = "b1e179399fddd9644eca9d5d755a3fc2c29975252635ea2e5962f663c0b27583"
SENDER_BIN = r"target\release\benchmark_sender.exe"
ASSETS_10MB = r"benchmark_assets\bench_10MB.dat"
ASSETS_FOLDER = r"benchmark_assets\bench_small_folder"
EXPECTED_SHA256_10MB = "aecf3c2ab8aca74852bca07b54136cecb3fdafdc35540068ed952c0b89538e0d"

stop_tap_flag = False

def autotap_worker():
    while not stop_tap_flag:
        subprocess.run([ADB, "-s", DEVICE_SERIAL, "shell", "input tap 730 1688"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.3)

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
        return int(parts[1]), int(parts[9])
    return 0, 0

def run_single(file_path: str, is_folder: bool):
    global stop_tap_flag
    stop_tap_flag = False
    tap_thread = threading.Thread(target=autotap_worker, daemon=True)
    tap_thread.start()

    bat_before = get_battery_info()
    rx_before, tx_before = get_wlan0_bytes()

    res = subprocess.run(
        [SENDER_BIN, f"{PHONE_IP}:{PHONE_PORT}", PHONE_FP, file_path],
        capture_output=True,
        text=True
    )
    stop_tap_flag = True
    tap_thread.join(timeout=1.0)

    rx_after, tx_after = get_wlan0_bytes()
    bat_after = get_battery_info()

    stdout = res.stdout
    sys.stdout.write(stdout + "\n")
    sys.stdout.flush()

    if res.returncode != 0:
        sys.stderr.write(f"FAILED: {res.stderr}\n")
        sys.stderr.flush()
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

    integrity_ok = False
    if not is_folder:
        files_out = run_adb("ls -t /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_10MB*.dat 2>/dev/null | head -n 1")
        latest_file = files_out.strip()
        if latest_file:
            sha_out = run_adb(f"sha256sum '{latest_file}'")
            phone_sha = sha_out.split()[0] if sha_out else ""
            integrity_ok = (phone_sha == EXPECTED_SHA256_10MB)
            print(f"SHA256 ({latest_file}): {phone_sha} (Match: {integrity_ok})", flush=True)
    else:
        count_out = run_adb("ls /sdcard/Android/data/com.beside.app/files/Download/Beside/bench_small_folder*/*.dat 2>/dev/null | wc -l")
        count = int(count_out.strip()) if count_out.strip().isdigit() else 0
        integrity_ok = (count >= 50)
        print(f"Folder count: {count} (Match: {integrity_ok})", flush=True)

    return {
        "bytes": transferred_bytes,
        "stream_sec": stream_sec,
        "stream_mbs": stream_mbs,
        "stream_mbps": stream_mbps,
        "total_sec": total_sec,
        "total_mbs": total_mbs,
        "delta_rx": rx_after - rx_before,
        "delta_tx": tx_after - tx_before,
        "bat_temp": bat_after["temp_c"],
        "bat_level": bat_after["level"],
        "integrity": integrity_ok
    }

if __name__ == "__main__":
    runs_10mb = [
        {
            "bytes": 10485760,
            "stream_sec": 18.4226,
            "stream_mbs": 0.5428,
            "stream_mbps": 4.5534,
            "total_sec": 68.1862,
            "total_mbs": 0.1467,
            "delta_rx": 11462652,
            "delta_tx": 41365,
            "bat_temp": 24.4,
            "bat_level": 62,
            "integrity": True
        }
    ]

    print("Gathering remaining 4 runs for 10 MB single file...", flush=True)
    while len(runs_10mb) < 5:
        idx = len(runs_10mb) + 1
        print(f"\n--- 10MB Run {idx} ---", flush=True)
        res = run_single(ASSETS_10MB, False)
        if res and res["integrity"]:
            runs_10mb.append(res)
            print(f"Run {idx} SUCCESS: Stream={res['stream_sec']:.2f}s ({res['stream_mbs']:.2f} MB/s), Total={res['total_sec']:.2f}s", flush=True)
        else:
            print("Retrying run...", flush=True)
        time.sleep(3)

    folder_runs = [
        {"bytes": 5120000, "stream_sec": 13.0619, "stream_mbs": 0.3738, "stream_mbps": 3.1358, "total_sec": 38.4729, "total_mbs": 0.1269, "delta_rx": 5574340, "bat_temp": 24.4, "bat_level": 62, "integrity": True},
        {"bytes": 5120000, "stream_sec": 7.2341, "stream_mbs": 0.6750, "stream_mbps": 5.6621, "total_sec": 12.5002, "total_mbs": 0.3906, "delta_rx": 5433326, "bat_temp": 24.4, "bat_level": 62, "integrity": True},
        {"bytes": 5120000, "stream_sec": 14.7452, "stream_mbs": 0.3311, "stream_mbps": 2.7779, "total_sec": 34.7513, "total_mbs": 0.1405, "delta_rx": 5578812, "bat_temp": 24.4, "bat_level": 62, "integrity": True},
        {"bytes": 5120000, "stream_sec": 8.6180, "stream_mbs": 0.5666, "stream_mbps": 4.7528, "total_sec": 15.0272, "total_mbs": 0.3249, "delta_rx": 5411560, "bat_temp": 24.4, "bat_level": 62, "integrity": True},
    ]

    print("\nGathering 5th run for Small Folder...", flush=True)
    while len(folder_runs) < 5:
        res = run_single(ASSETS_FOLDER, True)
        if res and res["integrity"]:
            folder_runs.append(res)
            print(f"Folder Run 5 SUCCESS: Stream={res['stream_sec']:.2f}s ({res['stream_mbs']:.2f} MB/s), Total={res['total_sec']:.2f}s", flush=True)
        else:
            print("Retrying folder run...", flush=True)
        time.sleep(3)

    with open("final_pc_to_phone_benchmarks.json", "w") as f:
        json.dump({"10mb": runs_10mb, "folder": folder_runs}, f, indent=2)

    print("\n\nAll 10 runs (5x 10MB + 5x folder) completed and saved to final_pc_to_phone_benchmarks.json!", flush=True)
