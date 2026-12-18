import os
import hashlib
import pathlib

BENCH_DIR = pathlib.Path("benchmark_assets")
BENCH_DIR.mkdir(exist_ok=True)

# 1. 10 MB File
file_10mb = BENCH_DIR / "bench_10MB.dat"
if not file_10mb.exists():
    # Deterministic pattern
    chunk = bytes((i % 256 for i in range(65536)))
    with open(file_10mb, "wb") as f:
        for _ in range(160): # 160 * 64KB = 10,485,760 bytes = 10 MB
            f.write(chunk)

hasher = hashlib.sha256()
with open(file_10mb, "rb") as f:
    while b := f.read(65536):
        hasher.update(b)
print(f"FILE: {file_10mb.name}")
print(f"SIZE: {file_10mb.stat().st_size} bytes")
print(f"SHA256: {hasher.hexdigest()}")

# 2. Small files folder (50 files of 100 KB = 5 MB)
folder_dir = BENCH_DIR / "bench_small_folder"
folder_dir.mkdir(exist_ok=True)
folder_hasher = hashlib.sha256()
total_folder_size = 0
for idx in range(50):
    subfile = folder_dir / f"small_{idx:03d}.dat"
    content = bytes(((idx + i) % 256 for i in range(102400)))
    subfile.write_bytes(content)
    total_folder_size += len(content)
    folder_hasher.update(content)

print(f"\nFOLDER: {folder_dir.name}")
print(f"COUNT: 50 files")
print(f"TOTAL_SIZE: {total_folder_size} bytes")
print(f"COMBINED_SHA256: {folder_hasher.hexdigest()}")
