# Requirements (v0.1)
Targets marked NFR are hypotheses until measured on real devices.

## Functional
Discovery and connection
- FR-1 Discover nearby devices on the local network; list name, device type, availability.
- FR-2 Remove stale devices after a timeout or on departure announcement.
- FR-3 If discovery fails, connect by QR code or manual IP:port.
- FR-4 QR carries only connection hints (address, port, expected fingerprint, one-time token); never grants trust.
- FR-5 Work on any network that gives IP connectivity between devices (Wi-Fi, hotspot, USB tethering), without internet.
Identity and pairing
- FR-6 Each device generates a keypair on first launch; identity = public-key fingerprint.
- FR-7 First contact requires pairing: compare a short code on both screens, or scan a QR.
- FR-8 Devices are Unknown, Paired, or Trusted (auto-accept).
- FR-9 User can view and revoke trusted devices.
Sending
- FR-10 Send text (including clipboard paste) to a chosen device.
- FR-11 Send one or more files of any type and size.
- FR-12 Windows drag-and-drop; Android Share sheet.
- FR-13 Show progress; cancel at any time.
Receiving
- FR-14 Receiver sees sender identity and transfer details (or text preview) and can accept or decline.
- FR-15 Trusted devices may auto-accept only if the user enabled it. [OPEN for v1]
- FR-16 Copy received text in one action; save or open received files.
- FR-17 User can turn receiving on or off; state always visible.
- FR-18 Never overwrite incoming files; auto-rename collisions.
- FR-19 Receiver checks free space before accepting.
Integrity and errors
- FR-20 Verify SHA-256 before finalising a file.
- FR-21 Failed or cancelled transfers leave no visible partial file; temp files cleaned up, including at startup.
- FR-22 Plain-language errors with a suggested action.
- FR-23 Sanitise incoming filenames (no separators, no reserved Windows names).
Activity
- FR-24 Lightweight list of current and recent transfers.
Multi-device and Groups (Beside Pro)
- FR-25 Select multiple paired devices and transfer files, folders, or text concurrently over independent TLS 1.3 streams.
- FR-26 Create and manage custom named device groups stored locally in device_groups.json.
- FR-27 When sending to a device group, automatically detect online vs offline members and proceed without stalling; log a consolidated summary item.
- FR-28 Mid-send modification safeguard: verify size and mtime before sending each batch file; abort cleanly with ERROR_FILE_MODIFIED_MID_SEND if modified.

## Non-functional
Performance
- NFR-1 Device appears within 1 s on a healthy network when app already running (1-3 s cold acceptable). Measure: announcement to UI display.
- NFR-2 Transfer starts within 200 ms of connection ready, excluding receiver approval. Measure: send tapped to first control message received.
- NFR-3 Text delivery feels instant (~100 ms on LAN after session established).
- NFR-4 Large-file throughput >= 80% of iperf3 baseline for the same device pair; medians over repeated runs; measure phone storage write speed separately.
- NFR-5 Bounded memory regardless of file size.
- NFR-6 UI stays responsive during transfers; throttled progress updates; no network/disk work on the UI thread.
Security and privacy
- NFR-7 Authenticated, encrypted sessions (TLS 1.3, pinned keys). No custom crypto.
- NFR-8 Unknown devices cannot send without explicit approval.
- NFR-9 Listen only while receiving is enabled.
- NFR-10 Discovery advertises only protocol version, port, short device ID, display name.
- NFR-11 Replay and impersonation prevented by session handshake and fresh per-session keys.
- NFR-12 Never log contents or secrets; do not store shared content beyond what the user saves.
- NFR-13 Private keys in platform secure storage where available.
- NFR-14 Control messages size-limited (e.g. 64 KB) and validated; malformed input closes the connection safely.
Reliability
- NFR-15 Corruption always detected; never report success if verification fails.
- NFR-16 Network loss mid-transfer fails cleanly within a defined timeout; no hangs.
- NFR-17 Tolerate network changes by refreshing discovery without restart.
Compatibility
- NFR-18 Windows 10/11 and Android phones/tablets. Minimum Android version [OPEN].
- NFR-19 Versioned protocol; unknown message types/versions handled safely.
- NFR-20 UI-independent core, testable and benchmarkable from a headless CLI.
Usability
- NFR-21 Common send takes at most three actions (content, device, done).
- NFR-22 No account, no internet required.
- NFR-23 Light/dark themes follow system; comfortable touch targets.
Maintainability
- NFR-24 Protocol spec is source of truth, with test vectors and automated protocol tests.
- NFR-25 Integration tests: large files, cancellation, interrupted connections, malformed input.
- NFR-26 Repeatable benchmark harness; results recorded per device and network.
Resource use
- NFR-27 Measure battery and CPU. Idle receiving has negligible impact; background operation stays under user control.
