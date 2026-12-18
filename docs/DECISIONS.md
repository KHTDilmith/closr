# DECISIONS.md — Autonomous Benchmark & Optimization Run
*Created: 2026-11-11 02:41 UTC*
*Network: Home Wi-Fi router ONLY (SSID: "Slt wifi"). No hotspot. User asleep.*

## Principles & Safety Rules
1. Physical device only (`7ad000dc`, Xiaomi Redmi Note 11).
2. Wire transfers over Wi-Fi (`wlan0`). USB for adb control/monitoring only.
3. Destination cleaned before every run (`rm -rf` + `mkdir -p`) to avoid auto-rename collision pollution.
4. Release builds only (`cargo --release`, `cargo ndk --release`, release APK).
5. Never edit shipped PC code; use config toggles (`autoAcceptTrusted: true`).
6. Zero custom cryptography; stream with bounded memory; non-overwriting rename.
7. Outliers never dropped; degraded links labeled explicitly; all runs recorded to `runs.csv`.

## Log of Decisions & Assumptions
- **D001 [2026-11-11 02:41 UTC]**: Archived old hotspot files (`report.md`, `runs.csv`, `PROGRESS.md`) to `archive/hotspot_run/`. Resetting all baselines cleanly for home router Wi-Fi (`Slt wifi`).
- **D002 [2026-11-11 02:41 UTC]**: Bench receiver uses port 61735; shipped Beside app uses port 61734. Beside.exe closed when benchmark binaries are tested on ports to avoid bind collisions.
- **D003 [2026-11-11 03:15 UTC]**: Target device authorized as Xiaomi Redmi Note 11 (`7ad000dc`) running Android 13 by explicit user authorization.
- **D004 [2026-11-11 04:00 UTC]**: Diagnosed Android userland FUSE re-copy and double-fsync latency (~456ms per file). Implemented `atomic_rename_noreplace` via `libc::syscall(SYS_renameat2, AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE)` on Linux/Android and `MoveFileExW` on Windows with directory descriptor sync on Unix and safe fallback. Verified 74% latency reduction on folder batches.
- **D005 [2026-11-11 04:30 UTC]**: Enabled `set_nodelay(true)` across CLI, core multi_sender, and rust_bridge to eliminate 40-200ms Nagle framing delays. Verified 61.9% latency reduction on Phone-to-PC 10MB transfers.
- **D006 [2026-11-11 05:00 UTC]**: Rejected chunk buffer size increases (256KB/1MB) as Wi-Fi PHY rate (57.8 Mbps) was the upper bound and larger buffers increased memory allocation variance without speed gains.
- **D007 [2026-11-11 05:30 UTC]**: Aligned all workspace manifests (`core`, `cli`, `rust_bridge`), Flutter apps (`app-windows`, `app-android`), and documentation to development version 0.3.0. Preserved all user working-tree changes without publishing or pushing.
