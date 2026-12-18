import subprocess, time, re, json, statistics

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SERIAL = "7ad000dc"
PC_IP = "10.95.38.185"
PHONE_IP = "10.95.38.184"
PORT = "61734"
PC_FP = "0b94162766a8b8b636c7e62a601da30464701f48cfa1ac73c3da7d91dee723bc"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
PHONE_CONFIG = "/data/local/tmp/bench_config"
PHONE_FOLDER = "/sdcard/Download/BesideBench/bench_small_folder"

# Clean up stale
subprocess.run(["taskkill", "/F", "/IM", "beside-cli.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subprocess.run([ADB, "-s", SERIAL, "shell", "pkill -9 benchmark_receiver; pkill -9 benchmark_sender"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(1.0)

# Start Windows receiver
recv_proc = subprocess.Popen([r"target\release\beside-cli.exe", PORT], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
time.sleep(1.5)

# Run Phone -> PC folder transfer
cmd = f"/data/local/tmp/benchmark_sender {PC_IP}:{PORT} {PC_FP} {PHONE_FOLDER} {PHONE_CONFIG} 'Phone Bench'"
res = subprocess.run([ADB, "-s", SERIAL, "shell", cmd], capture_output=True, text=True)

time.sleep(1.0)
recv_proc.terminate()
recv_out, _ = recv_proc.communicate()

print("=== RAW SENDER STDOUT ===")
for l in res.stdout.splitlines():
    if "[GAP_" in l or "[BENCH_RESULT]" in l:
        print(l)

print("=== RAW SENDER STDERR ===")
if res.stderr:
    print(res.stderr)

print("=== RAW RECV OUTPUT ===")
for l in recv_out.splitlines():
    if "[GAP_" in l or "[BENCH_RECV" in l:
        print(l)
