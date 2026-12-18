import hashlib
import json
import math
import os
import re
import shutil
import statistics
import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
IPERF3_WIN = (
    r"C:\Users\KHThi\AppData\Local\Microsoft\WinGet\Packages\ar51an.iPerf3_Microsoft.Winget.Source_8wekyb3d8bbwe\iperf3.exe"
)
PC_RECEIVER = r"target\release\bench_recv_p2p.exe"
PHONE_SENDER = "/data/local/tmp/benchmark_sender"
PORT = "61735"
PC_IP = "10.95.38.185"
PHONE_IP = "10.95.38.184"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PC_DEST = os.path.expanduser(r"~\Downloads\Beside")

PHONE_FILE_10MB = "/sdcard/Download/BesideBench/bench_10MB.dat"
PHONE_FILE_5MB = "/sdcard/Download/BesideBench/bench_5MB.dat"
PHONE_FOLDER_50 = "/sdcard/Download/BesideBench/bench_small_folder"


def run_adb(cmd: str) -> str:
  res = subprocess.run([ADB, "shell", cmd], capture_output=True, text=True)
  return res.stdout.strip()


def get_wlan1_tx_bytes() -> int:
  try:
    out = run_adb("cat /proc/net/dev | grep wlan1")
    # format: wlan1: rx_bytes rx_packets ... tx_bytes tx_packets ...
    parts = out.split(":")[1].split()
    return int(parts[8])
  except Exception:
    return 0


def cleanup():
  subprocess.run(
      ["taskkill", "/F", "/IM", "bench_recv_p2p.exe"], capture_output=True
  )
  subprocess.run(
      ["taskkill", "/F", "/IM", "benchmark_receiver.exe"], capture_output=True
  )
  subprocess.run(
      ["taskkill", "/F", "/IM", "benchmark_sender.exe"], capture_output=True
  )
  subprocess.run(["taskkill", "/F", "/IM", "iperf3.exe"], capture_output=True)
  run_adb(
      "killall -9 benchmark_receiver benchmark_sender iperf3 2>/dev/null; pkill"
      " -9 benchmark_sender 2>/dev/null; pkill -9 iperf3 2>/dev/null"
  )
  time.sleep(0.5)


def run_iperf_phone_to_pc(duration=3) -> float:
  cleanup()
  server = subprocess.Popen(
      [IPERF3_WIN, "-s", "-1", "-p", "61735"],
      stdout=subprocess.PIPE,
      stderr=subprocess.PIPE,
  )
  time.sleep(0.8)
  res = run_adb(f"iperf3 -c {PC_IP} -p 61735 -t {duration} -J")
  time.sleep(0.5)
  server.terminate()
  try:
    d = json.loads(res)
    bps = d["end"]["sum_sent"]["bits_per_second"]
    return bps / 8.0 / (1024.0 * 1024.0)
  except Exception:
    return 0.0


def run_transfer_phone_to_pc(phone_path: str):
  cleanup()
  if os.path.exists(PC_DEST):
    shutil.rmtree(PC_DEST)
  os.makedirs(PC_DEST, exist_ok=True)

  # Start receiver with file redirection to prevent Windows pipe buffer stalls (>64 KB)
  log_fp = open("bench_recv_session.log", "w")
  rx_proc = subprocess.Popen(
      [PC_RECEIVER, PORT], stdout=log_fp, stderr=subprocess.STDOUT
  )
  time.sleep(1.0)

  tx_start = get_wlan1_tx_bytes()
  send_cmd = (
      f"{PHONE_SENDER} {PC_IP}:{PORT} {PC_FP} {phone_path}"
      " /data/local/tmp/bench_config 'Phone Bench'"
  )

  t0 = time.perf_counter()
  proc = subprocess.run([ADB, "shell", send_cmd], capture_output=True, text=True)
  t1 = time.perf_counter()
  tx_end = get_wlan1_tx_bytes()

  time.sleep(0.5)
  rx_proc.terminate()
  log_fp.close()

  wall_sec = t1 - t0
  out = proc.stdout + proc.stderr

  speed_mbs = 0.0
  m_speed = re.search(r"EndToEndThroughputMBs:\s*([\d\.]+)", out)
  if m_speed:
    speed_mbs = float(m_speed.group(1))

  # Count files and verify on PC
  total_files_rec = 0
  total_bytes_rec = 0
  sha_list = []
  for root, dirs, files in os.walk(PC_DEST):
    for f in files:
      total_files_rec += 1
      p = os.path.join(root, f)
      total_bytes_rec += os.path.getsize(p)
      with open(p, "rb") as fp:
        sha_list.append(hashlib.sha256(fp.read()).hexdigest())

  tx_bytes_delta = tx_end - tx_start

  return {
      "wall_sec": wall_sec,
      "speed_mbs": (
          speed_mbs
          if speed_mbs > 0
          else (total_bytes_rec / 1024.0 / 1024.0 / wall_sec)
      ),
      "files_rec": total_files_rec,
      "bytes_rec": total_bytes_rec,
      "tx_bytes_delta": tx_bytes_delta,
      "sha_count": len(sha_list),
      "first_sha": sha_list[0] if sha_list else "",
  }


print("=====================================================================")
print("=== DIRECTION 2: PHONE -> PC ON 2.4 GHz BENCHMARK SUITE ===")
print("=====================================================================")

# ---------------- PART 1: 10 MB SINGLE FILE x 10 RUNS ----------------
print("\n--- PART 1: 10 MB SINGLE FILE (10 RUNS WITH IPERF3 BRACKETS) ---")
runs_10mb = []
if os.path.exists("phone_to_pc_2ghz_results.json"):
  with open("phone_to_pc_2ghz_results.json", "r") as f:
    saved = json.load(f)
    if len(saved.get("runs_10mb", [])) == 10:
      runs_10mb = saved["runs_10mb"]
      print("Loaded existing 10 runs for 10 MB single file.")

if not runs_10mb:
  for r in range(1, 11):
    ib = run_iperf_phone_to_pc(3)
    res = run_transfer_phone_to_pc(PHONE_FILE_10MB)
    ia = run_iperf_phone_to_pc(3)
    res["run"] = r
    res["iperf_before"] = ib
    res["iperf_after"] = ia
    runs_10mb.append(res)
    print(
        f"Run {r:02}/10: Wall={res['wall_sec']:.3f}s | Speed={res['speed_mbs']:.2f}"
        f" MB/s | Bytes={res['bytes_rec']} | wlan1_tx={res['tx_bytes_delta']} |"
        f" iperf=[{ib:.2f} -> {ia:.2f}] MB/s"
    )
    time.sleep(1.0)

# ---------------- PART 2: 50x100 KB FOLDER vs 1x5.12 MB BOUND x 10 INTERLEAVED PAIRS ----------------
print("\n--- PART 2: 50x100 KB vs 1x5.12 MB MODEL-FREE BOUND (10 PAIRS) ---")
pairs_bound = []
for p in range(1, 11):
  ib = run_iperf_phone_to_pc(3)

  # Condition A: Folder 50x100 KB
  res_folder = run_transfer_phone_to_pc(PHONE_FOLDER_50)

  # Condition B: Single 5.12 MB
  res_single = run_transfer_phone_to_pc(PHONE_FILE_5MB)

  ia = run_iperf_phone_to_pc(3)

  ratio = res_folder["wall_sec"] / res_single["wall_sec"]
  delta_t = res_folder["wall_sec"] - res_single["wall_sec"]

  record = {
      "pair": p,
      "iperf_before": ib,
      "iperf_after": ia,
      "folder": res_folder,
      "single": res_single,
      "ratio": ratio,
      "delta_t": delta_t,
  }
  pairs_bound.append(record)
  print(
      f"Pair {p:02}/10: Folder={res_folder['wall_sec']:.3f}s"
      f" ({res_folder['files_rec']} files) | Single={res_single['wall_sec']:.3f}s"
      f" | Ratio={ratio:.2f}x | DeltaT={delta_t:.3f}s | iperf=[{ib:.2f} ->"
      f" {ia:.2f}] MB/s"
  )
  time.sleep(1.0)

# Save full results
with open("phone_to_pc_2ghz_results.json", "w") as f:
  json.dump({"runs_10mb": runs_10mb, "pairs_bound": pairs_bound}, f, indent=2)

print("\nSaved phone_to_pc_2ghz_results.json successfully!")
