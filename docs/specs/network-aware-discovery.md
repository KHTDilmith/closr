# Enhancement: Robust Network-Aware Nearby Device Discovery (Windows & Android)

I have encountered a frustrating issue with Beside's nearby device discovery mechanism. I want you to investigate the root cause and implement a robust solution that handles network connectivity changes automatically on **both Windows and Android**.

The goal is to ensure that devices can discover each other regardless of whether the application was opened before or after connecting to Wi-Fi.

## 1. Scenario A: Android Starts Without a Network Connection

Follow this exact scenario:

1. Connect a Windows PC to a Wi-Fi network.
2. Open Beside on the Windows PC.
3. Open Beside on an Android phone while Wi-Fi is turned OFF.
4. Keep the Android application running in the foreground.
5. Enable Wi-Fi on the Android phone and connect it to the same network as the Windows PC.
6. Wait for nearby device discovery.

**Expected behavior:**
- The Android phone should automatically become discoverable by the Windows PC.
- The Windows app should display the Android phone in its nearby devices list.
- Other Android devices should also be able to discover the newly connected phone.
- No application restart or manual refresh should be necessary.

**Actual behavior:**
- The Windows PC cannot discover the Android phone.
- Other Android devices also cannot discover it.
- However, the Android phone can discover other nearby devices.
- Restarting the Android application after connecting to Wi-Fi fixes the issue.

## 2. Scenario B: Windows Starts Without a Network Connection

I also want you to test the reverse scenario. Do not assume that fixing Android automatically fixes Windows.

Follow this exact scenario:

1. Connect an Android phone to a Wi-Fi network.
2. Open Beside on the Android phone.
3. Open Beside on a Windows PC while the PC is NOT connected to any network.
4. Keep the Windows application running.
5. Connect the Windows PC to the same Wi-Fi network as the Android phone.
6. Wait for nearby device discovery.

**Expected behavior:**
- The Windows PC should automatically initialize its discovery mechanism after connecting to Wi-Fi.
- The Android phone should automatically discover and display the Windows PC.
- Other nearby devices should also be able to discover the Windows PC.
- No application restart or manual refresh should be necessary.

**Important:** Investigate whether Windows has the same underlying lifecycle issue as Android or whether it has a separate platform-specific problem.

## 3. Scenario C: Network Disconnection and Reconnection

Test this on BOTH Windows and Android:

1. Open Beside on both devices while connected to the same Wi-Fi network.
2. Confirm that they can discover each other.
3. Disconnect one device from Wi-Fi without closing Beside.
4. Reconnect it to the same Wi-Fi network.
5. Check whether discovery automatically resumes.
6. Repeat the test using a different Wi-Fi network.

**Expected behavior:**
- Devices should handle temporary network disconnections gracefully.
- Discovery should automatically resume after reconnection.
- Updated IP addresses and network interfaces should be detected.
- No application restart should be required.

## 4. Root Cause Investigation

Investigate the complete discovery lifecycle on both platforms.

Pay particular attention to:

- Network interface and IP address detection.
- Discovery listener/server initialization.
- Network availability monitoring.
- Wi-Fi connection and disconnection events.
- Socket binding and rebinding.
- UDP broadcast or multicast configuration, depending on the existing implementation.
- Multicast group memberships and network interface selection.
- Stale IP addresses and outdated network interface references.
- Android network callbacks and application lifecycle.
- Windows network change notifications and interface availability.
- Background workers and discovery task initialization.
- Whether discovery announcements continue after network changes.
- Whether existing sockets or listeners become invalid after a network transition.

Determine whether the issue originates in:
- The shared Rust networking core.
- Android-specific networking code.
- Windows-specific networking code.
- Communication between the platform layer and the shared core.

Do not assume both platforms have the same root cause.

## 5. Required Implementation

Implement a robust, network-aware discovery lifecycle for both Windows and Android.

The solution must:

1. Monitor network availability and connectivity changes on both platforms.
2. Initialize discovery automatically when a usable network becomes available.
3. Stop and release outdated networking resources when the network changes.
4. Rebind sockets and update network interface information when necessary.
5. Resume discovery automatically after Wi-Fi reconnection.
6. Update device announcements using the current network configuration.
7. Handle repeated network connection/disconnection cycles.
8. Prevent duplicate listeners, sockets, discovery workers, and background tasks.
9. Handle network transitions without crashing or freezing the application.
10. Avoid unnecessary polling and excessive resource consumption.
11. Ensure both platforms can discover devices that connect to the network later.
12. Preserve the existing discovery and communication architecture wherever possible.

## 6. Important Compatibility Requirements

These requirements must not be violated:

- **Nearby device discovery must remain continuously active whenever a usable network is available.**
- Users must not need to manually restart the application or discovery mechanism.
- The existing shield/pairing mode is separate from device discovery. It should only remain open for approximately one minute when activated.
- Do not accidentally make continuous discovery dependent on the temporary shield/pairing window.
- Preserve existing device pairing, authentication, and security mechanisms.
- Do not weaken security protections to make discovery work.
- Maintain compatibility between Windows and Android devices.

## 7. Testing Matrix

You must test both platforms independently and verify cross-platform discovery.

| Test scenario | Windows | Android |
|---|---|---|
| App starts with Wi-Fi connected | Verify | Verify |
| App starts without Wi-Fi, then connects | Verify | Verify |
| Wi-Fi disconnects while app is running | Verify | Verify |
| Wi-Fi reconnects without restarting app | Verify | Verify |
| Device switches to another Wi-Fi network | Verify | Verify |
| Repeated connection/disconnection cycles | Verify | Verify |
| Multiple devices connect at different times | Verify | Verify |

Also verify these cross-platform combinations:

- Windows starts first; Android connects later.
- Android starts first; Windows connects later.
- Both applications start without network connectivity and connect later.
- Windows disconnects and reconnects while Android remains connected.
- Android disconnects and reconnects while Windows remains connected.
- Multiple Android devices and Windows PCs discover each other correctly.

## 8. Implementation Workflow

Before changing anything:

1. Examine the existing project architecture.
2. Understand how discovery works in the shared Rust core and both platform implementations.
3. Trace the full lifecycle from network detection to device announcements and discovery.
4. Identify the root cause separately for Windows and Android.
5. Determine which components actually need modification.

Then implement the fixes.

Avoid:
- Superficial UI-only fixes.
- Restarting discovery through arbitrary timers.
- Unnecessary polling loops.
- Creating duplicate discovery services.
- Rewriting working networking components without justification.
- Fixing only Android while ignoring Windows.

## 9. Final Verification and Report

After implementation, provide:

1. **Root cause:** Explain what was broken on Android and Windows.
2. **Implementation:** Explain how the new network-aware discovery lifecycle works.
3. **Modified files:** List the files and components changed.
4. **Testing:** Report the scenarios tested separately on Windows and Android.
5. **Results:** Clearly distinguish tests actually performed from tests that could not be performed.
6. **Remaining issues:** Document any limitations or unresolved problems.

Do not claim that a scenario works unless it has actually been tested.

---

## Main Objective

Beside should intelligently handle network connectivity changes on BOTH Windows and Android.

Whether a user opens the application before connecting to Wi-Fi, disconnects and reconnects, or switches networks while the application is running, nearby device discovery must recover automatically.

**The user experience should be seamless: connect to the same Wi-Fi network, open Beside, and let devices discover each other automatically. No application restarts, manual workarounds, or unnecessary user intervention.**