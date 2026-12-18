import hashlib
import pathlib
import os

BENCH_DIR = pathlib.Path("benchmark_assets")
BENCH_DIR.mkdir(exist_ok=True)

assets_meta = {}

def get_sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()

# 1. bench_10MB.dat: 10,485,760 bytes
f10 = BENCH_DIR / "bench_10MB.dat"
pattern_64k = bytes((i % 256 for i in range(65536)))
with open(f10, "wb") as f:
    for _ in range(160):
        f.write(pattern_64k)

size10 = f10.stat().st_size
sha10 = get_sha256(f10)
assets_meta["bench_10MB.dat"] = {"size": size10, "sha256": sha10, "type": "file"}
print(f"Created {f10.name}: {size10} bytes, SHA256: {sha10}")

# 2. bench_5_12MB.dat: 5,120,000 bytes
f5 = BENCH_DIR / "bench_5_12MB.dat"
with open(f5, "wb") as f:
    # 5,120,000 bytes: 50 chunks of 102,400 bytes
    for idx in range(50):
        chunk = bytes(((idx + i) % 256 for i in range(102400)))
        f.write(chunk)

size5 = f5.stat().st_size
sha5 = get_sha256(f5)
assets_meta["bench_5_12MB.dat"] = {"size": size5, "sha256": sha5, "type": "file"}
print(f"Created {f5.name}: {size5} bytes, SHA256: {sha5}")

# 3. bench_small_folder: 50 files x 100 KB = 5,120,000 bytes
d_small = BENCH_DIR / "bench_small_folder"
d_small.mkdir(exist_ok=True)
folder_files_small = []
h_folder_small = hashlib.sha256()
tot_small = 0
for idx in range(50):
    p = d_small / f"file_{idx:03d}.dat"
    data = bytes(((idx + i) % 256 for i in range(102400)))
    p.write_bytes(data)
    h_file = hashlib.sha256(data).hexdigest()
    h_folder_small.update(data)
    tot_small += len(data)
    folder_files_small.append({"name": p.name, "size": len(data), "sha256": h_file})

assets_meta["bench_small_folder"] = {
    "count": 50,
    "size": tot_small,
    "combined_sha256": h_folder_small.hexdigest(),
    "files": folder_files_small,
    "type": "folder"
}
print(f"Created {d_small.name}: 50 files, {tot_small} bytes, Combined SHA256: {h_folder_small.hexdigest()}")

# 4. bench_big_folder: 500 files x 10 KB = 5,120,000 bytes
d_big = BENCH_DIR / "bench_big_folder"
d_big.mkdir(exist_ok=True)
folder_files_big = []
h_folder_big = hashlib.sha256()
tot_big = 0
for idx in range(500):
    p = d_big / f"file_{idx:04d}.dat"
    data = bytes(((idx + i) % 256 for i in range(10240)))
    p.write_bytes(data)
    h_file = hashlib.sha256(data).hexdigest()
    h_folder_big.update(data)
    tot_big += len(data)
    folder_files_big.append({"name": p.name, "size": len(data), "sha256": h_file})

assets_meta["bench_big_folder"] = {
    "count": 500,
    "size": tot_big,
    "combined_sha256": h_folder_big.hexdigest(),
    "files": folder_files_big,
    "type": "folder"
}
print(f"Created {d_big.name}: 500 files, {tot_big} bytes, Combined SHA256: {h_folder_big.hexdigest()}")

import json
with open("benchmark_assets/manifest.json", "w") as f:
    json.dump(assets_meta, f, indent=2)
print("Asset manifest written to benchmark_assets/manifest.json")
