# Product spec (v0.2.0)

## Problem
The user often needs to give a small thing (text, command, snippet, .env file, PDF, image, ZIP, any file) to a person or device
right beside them. Today: open a messenger, find the chat, send, download elsewhere; or USB drive; or copy/paste.
That is slow for something that should be instant.

## Product
A dedicated, local-first sharing app. Not a messenger. Files go directly between devices on the local network, not through a cloud server.
Priorities, in order: low transfer-start latency, high throughput, instant-feeling text, fast discovery, smooth UI,
minimal interaction, reliability across local network types, privacy and security.

## Platforms
Windows PC, Android phone, Android tablet. iOS, macOS, and Linux are planned for future versions.

## Main screen (single screen for common tasks)
App name + status pill (e.g. "Ready to receive"), text/code input, Paste action, Files action,
Windows drag-and-drop, nearby-device list with availability, transfer progress, lightweight recent activity strip,
settings (receive mode, trusted devices, save location, device name).
Entry points: Android Share sheet; Windows right-click "Send with Beside"; Windows Explorer SendTo shortcut.

## Primary flow
1. Open app. 2. Paste text or pick files/folders. 3. Tap a nearby device or select multiple peers (Beside Pro).
4. Receiver sees sender and details (name, size, type or text preview) and accepts or declines
   (unless a trusted-device policy allows auto-accept, available in Beside Pro).
5. Transfer starts as soon as the connection is ready. 6. Receiver copies text or saves files.

## Supported content
Plain text, code, terminal commands, .env, PDF, images, ZIP, any file. Beside Free supports up to 1 MB per transfer and 40 characters for text. Beside Pro unlocks unlimited file sizes, batch folders, and full text payloads (up to 1 MB protocol max). Receiver checks free space first.

## Multi-Device Sharing & Device Groups (Beside Pro)
Beside Pro unlocks simultaneous multi-device fanout transfers: select multiple paired peers to stream files concurrently over independent TLS 1.3 connections. Frequently used devices can be organized into local Device Groups (`device_groups.json`). Offline members are cleanly skipped without blocking active transfers.

## Connection coverage
Any network with IP connectivity between devices (shared Wi-Fi, phone hotspot).
Fallback when discovery fails: QR code or manual IP:port.
Windows tray and Android background receiving are supported.
Networks with client/AP isolation enabled cannot pass direct peer traffic; the app and support guides explain this limitation and troubleshooting steps.

## Policies (defaults)
Never overwrite (auto-rename). Write to .part, verify hash, then finalise. Mid-send source file changes abort cleanly (`ERROR_FILE_MODIFIED_MID_SEND`).
No accounts. No mandatory cloud.

## Out of scope
Cloud/relay servers, accounts, social feeds, resume of interrupted streams, Wi-Fi Direct, Bluetooth data transfer.
