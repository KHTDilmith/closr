import subprocess, time, re

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PC_IP = "192.168.1.20"
PHONE_IP = "192.168.1.21"
PORT = "61734"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_CONFIG = "/data/local/tmp/bench_config"
PHONE_10MB = "/sdcard/Download/BesideBench/bench_10MB.dat"

# 1. Start Windows receiver
recv_proc = subprocess.Popen([r"target\release\beside-cli.exe", PORT], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
time.sleep(1.2)

# 2. Run Phone -> PC transfer
cmd = f"/data/local/tmp/benchmark_sender {PC_IP}:{PORT} {PC_FP} {PHONE_10MB} {PHONE_CONFIG} 'Phone Bench'"
res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)
print("--- SENDER OUTPUT ---")
print(res.stdout)

recv_proc.terminate()
out, _ = recv_proc.communicate()
print("--- RECEIVER OUTPUT ---")
print(out)
