import socket
import subprocess
import threading
import time

ADB = r"C:\Users\KHThi\AppData\Local\Android\Sdk\platform-tools\adb.exe"
PC_IP = "192.168.1.20"

for port in [61734, 61735]:
    print(f"\n--- Testing Inbound TCP Probe on Port {port} ---")
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", port))
    s.listen(1)
    s.settimeout(5.0)

    def probe(p):
        time.sleep(0.5)
        # In Android toybox, nc is 'nc' or 'toybox nc'
        cmd = f"echo 'PROBE_{p}' | nc -w 3 {PC_IP} {p}"
        res = subprocess.run([ADB, "-s", "7ad000dc", "shell", cmd], capture_output=True, text=True)
        print(f"Phone probe ({p}) ret={res.returncode} out={res.stdout.strip()} err={res.stderr.strip()}")

    th = threading.Thread(target=probe, args=(port,))
    th.start()

    try:
        conn, addr = s.accept()
        print(f"SUCCESS! Port {port} accepted connection from: {addr}")
        data = conn.recv(1024)
        print(f"Received from phone: {data}")
        conn.close()
    except Exception as e:
        print(f"Port {port} probe failed: {e}")
    finally:
        s.close()
        th.join()
