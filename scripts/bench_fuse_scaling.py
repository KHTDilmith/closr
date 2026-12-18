import subprocess
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"

phone_script = """
import time, os, threading

DEST_DIR = '/sdcard/Download/BesideBench/fuse_scaling'
os.makedirs(DEST_DIR, exist_ok=True)
chunk = b'x' * 102400

for threads in [1, 2, 4]:
    for f in os.listdir(DEST_DIR):
        try: os.unlink(os.path.join(DEST_DIR, f))
        except: pass
    
    files_per_thread = 50 // threads
    
    def worker(tid):
        for i in range(files_per_thread):
            path = f"{DEST_DIR}/t{tid}_f{i}.dat"
            with open(path, 'wb') as fp:
                fp.write(chunk)
                fp.flush()
                os.fsync(fp.fileno())
    
    t0 = time.perf_counter()
    ths = [threading.Thread(target=worker, args=(t,)) for t in range(threads)]
    for th in ths: th.start()
    for th in ths: th.join()
    t1 = time.perf_counter()
    elapsed = t1 - t0
    total_files = files_per_thread * threads
    print(f"THREADS_{threads}: files={total_files} time_sec={elapsed:.3f} ms_per_file={elapsed/total_files*1000:.1f} mb_per_sec={total_files*100/1024/elapsed:.2f}")
"""

# Push script to phone and run with python3 or check if python3 exists on phone
# Wait, does the phone have python3? Let's check or write a small rust binary or shell script.
with open("scripts/fuse_test.py", "w") as f:
    f.write(phone_script)

res = subprocess.run([ADB, "shell", "which python3 || which python"], capture_output=True, text=True)
print("Phone python:", res.stdout.strip())
