import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
SENDER = r"target\release\benchmark_sender.exe"
PHONE_IP = "10.95.38.184"
PORT = "61735"
PHONE_FP = "6b68309018e70d55cdc6cc5bb94816b1441a555803f6fd033cdc17b95cdd1028"
TEST_FOLDER = r"benchmark_assets\bench_small_folder"

def run_once():
    subprocess.run([ADB, "shell", "killall -9 benchmark_receiver benchmark_receiver_opt_c 2>/dev/null; pkill -9 benchmark_receiver 2>/dev/null"], capture_output=True)
    subprocess.run(["taskkill", "/F", "/IM", "benchmark_sender.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.5)
    
    subprocess.run([ADB, "shell", "rm -rf /sdcard/Download/BesideBench/Received; mkdir -p /sdcard/Download/BesideBench/Received"], capture_output=True)
    subprocess.run([ADB, "shell", f"/data/local/tmp/benchmark_receiver_opt_c {PORT} > /data/local/tmp/bench_recv.log 2>&1 &"], capture_output=True)
    time.sleep(1.0)
    
    res = subprocess.run([SENDER, f"{PHONE_IP}:{PORT}", PHONE_FP, TEST_FOLDER], capture_output=True, text=True)
    out = res.stdout + res.stderr
    timing_lines = [l for l in out.splitlines() if "[TIMING]" in l or "TLS connected" in l]
    return timing_lines

print("=== MEASURING TCP, TLS HANDSHAKE, AND MANIFEST EXCHANGE (5 RUNS) ===")
for i in range(5):
    timings = run_once()
    print(f"Run {i+1}:", timings)
    time.sleep(0.8)
