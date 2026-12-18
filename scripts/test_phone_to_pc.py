import os
import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
PC_RECEIVER = r"target\release\benchmark_receiver.exe"
PHONE_SENDER = "/data/local/tmp/benchmark_sender"
PORT = "61735"
PC_IP = "10.95.38.185"

# Clean up
subprocess.run(["taskkill", "/F", "/IM", "benchmark_receiver.exe"], capture_output=True)
subprocess.run([ADB, "shell", "pkill -9 benchmark_sender"], capture_output=True)
subprocess.run([ADB, "shell", "mkdir -p /data/local/tmp/bench_config"], capture_output=True)
time.sleep(0.5)

log_path = "pc_recv.log"
if os.path.exists(log_path):
    os.remove(log_path)

rx_log = open(log_path, "w", buffering=1)
rx_proc = subprocess.Popen([PC_RECEIVER, PORT], stdout=rx_log, stderr=subprocess.STDOUT)
time.sleep(1.0)

# Read PC fingerprint from log
with open(log_path, "r") as f:
    log_content = f.read()

print("PC Log so far:\n", log_content)
pc_fp = None
for line in log_content.splitlines():
    if "Receiver fingerprint:" in line:
        pc_fp = line.split("Receiver fingerprint:")[1].strip()

if not pc_fp:
    pc_fp = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"

print(f"PC receiver running (PID {rx_proc.pid}), listening on {PORT}, FP={pc_fp}")

send_cmd = f"{PHONE_SENDER} {PC_IP}:{PORT} {pc_fp} /sdcard/Download/BesideBench/phone_test/test.bin /data/local/tmp/bench_config 'Redmi Phone'"
print("Executing phone sender:", send_cmd)
t0 = time.perf_counter()
p = subprocess.run([ADB, "shell", send_cmd], capture_output=True, text=True)
t1 = time.perf_counter()

print("Elapsed:", t1 - t0)
print("Phone sender stdout:", p.stdout)
print("Phone sender stderr:", p.stderr)

time.sleep(1.0)
rx_proc.terminate()
rx_log.close()

with open(log_path, "r") as f:
    print("PC receiver full log:")
    print(f.read())
