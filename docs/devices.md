# Test Devices & Hardware Environment
Devices: Redmi Note 11 (older, slower: worst-case), Redmi Note 15 (newest behaviour), Android emulator, Windows PC (Wi-Fi vs Ethernet [OPEN]).
Android versions: not yet confirmed [OPEN].
Emulator: sits behind a virtual router (PC is 10.0.2.2; PC reaches it only via adb forward). Valid for protocol and file handling via manual IP:port. NOT valid for mDNS discovery or throughput.
Xiaomi MIUI/HyperOS: aggressive background killing; separate permission dialogs; check Autostart and battery settings later.
Spike order: (1) Flutter + Rust hello-world on emulator and both phones; (2) Windows CLI loopback with TLS pinning, large file, flat memory;
(3) Windows to emulator via adb forward; (4) Windows to phones over Wi-Fi with mDNS; (5) phone hotspot; (6) USB tethering via manual gateway address; (7) iperf3 baselines then app benchmarks (medians of repeated runs).
Pass: verified hash, flat memory, real device-to-device run.

## Milestone M3 Tool Versions (Verified)
- **Android NDK**: `27.1.12297006` (Release `r27b`, installed at `AppData\Local\Android\Sdk\ndk\27.1.12297006`)
- **Rust Targets**:
  - `aarch64-linux-android` (arm64-v8a)
  - `x86_64-linux-android` (x86_64)
  - `x86_64-pc-windows-msvc` (host / Windows desktop)
- **flutter_rust_bridge_codegen**: `2.13.0`
- **cargo-ndk**: `4.1.2`
- **Flutter**: `3.47.6` (Channel stable, revision `5fc346839b`, Dart `3.13.5`)
- **JDK**: OpenJDK `25.0.3` (build 25.0.3+-15898627-b508.16, Android Studio JBR)
- **mdns-sd**: `0.21.6` (Milestone M2b pure-Rust mDNS discovery)


## Verified Physical Devices (Milestone M3)
- **Redmi Note 11**: Model `2201117TG`, Android `13` — **M3-verified (self-test PASS)**
- **Redmi Note 15**: Model `2510DRA23E`, Android `16` — **M3-verified (self-test PASS)**

