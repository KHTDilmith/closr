import hashlib
import os
import shutil
import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
PC_RECEIVER = r"target\release\bench_recv_p2p.exe"
PHONE_SENDER = "/data/local/tmp/benchmark_sender"
PORT = "61735"
PC_IP = "10.95.38.185"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PC_DEST = os.path.expanduser(r"~\Downloads\Beside")

# Clean PC destination
if os.path.exists(PC_DEST):
  shutil.rmtree(PC_DEST)
os.makedirs(PC_DEST, exist_ok=True)

# Start PC receiver
rx_proc = subprocess.Popen([PC_RECEIVER, PORT])
time.sleep(1.0)

# Run Phone sender
send_cmd = (
    f"{PHONE_SENDER} {PC_IP}:{PORT} {PC_FP}"
    " /sdcard/Download/BesideBench/bench_10MB.dat /data/local/tmp/bench_config"
    " 'Phone Bench'"
)
print("Executing phone sender:", send_cmd)
t0 = time.perf_counter()
p = subprocess.run([ADB, "shell", send_cmd], capture_output=True, text=True)
t1 = time.perf_counter()

print(f"Elapsed: {t1 - t0:.3f} s")
print("Phone stdout:", p.stdout)
print("Phone stderr:", p.stderr)

time.sleep(0.5)
rx_proc.terminate()

# Check PC received files
rec_files = os.listdir(PC_DEST)
print("PC Received files:", rec_files)
for rf in rec_files:
  fp = os.path.join(PC_DEST, rf)
  size = os.path.getsize(fp)
  with open(fp, "rb") as f:
    h = hashlib.sha256(f.read()).hexdigest()
  print(f"File: {rf}, size: {size} bytes, sha256: {h}")
