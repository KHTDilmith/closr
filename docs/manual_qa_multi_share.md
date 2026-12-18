# Manual QA Checklist: Multi-Device Sharing & Device Groups

This manual verification checklist covers real-world multi-device behavior that cannot be fully automated without physical hardware present.

## Test Environment
- **Device A (Sender)**: Windows PC or Android Phone running Beside
- **Device B (Receiver 1)**: Android Phone (paired with Device A)
- **Device C (Receiver 2)**: Android Tablet or 2nd PC (paired with Device A)
- **Network**: Same local Wi-Fi network (or mobile hotspot with AP isolation disabled)

---

## Scenarios

### 1. Multi-Device Selection & Free vs. Pro Upsell
- [ ] **Step 1.1**: With Device A on Free tier, open Beside. Ensure Device B and Device C appear in Nearby Devices.
- [ ] **Step 1.2**: Tap the "Select" mode toggle in the Nearby Devices header.
- [ ] **Step 1.3**: Select Device B (first recipient). Observe checkbox turns active and bottom action bar shows "1 selected".
- [ ] **Step 1.4**: Attempt to select Device C (second recipient).
  - **Expected**: Beside Pro upgrade sheet appears ("Multi-Device Sharing is a Beside Pro feature"). Selection count remains 1.
- [ ] **Step 1.5**: Activate Pro on Device A (or enter test license key). Select Device C.
  - **Expected**: Both devices selected ("2 selected" in sticky action bar).

### 2. Multi-Device Transfer Execution & Aggregate Progress
- [ ] **Step 2.1**: With Devices B and C selected on Device A, tap "Send Files" from the multi-select action bar.
- [ ] **Step 2.2**: Choose 2-3 files.
  - **Expected**: Transfer initiates simultaneously to Device B and Device C.
  - **Expected**: Active Transfer Dock shows "Sharing with 2 devices" and aggregate completion ("0/2 delivered").
- [ ] **Step 2.3**: Tap the Active Transfer Dock.
  - **Expected**: `MultiPeerTransferSheet` opens showing overall progress bar, overall throughput, and individual cards for Device B and Device C.

### 3. Receiver Decline Handling
- [ ] **Step 3.1**: Send a batch of files to Device B and Device C.
- [ ] **Step 3.2**: On Device B, tap "Accept". On Device C, tap "Decline".
  - **Expected**: Device B completes successfully.
  - **Expected**: Device C marks "Declined" in Device A's `MultiPeerTransferSheet`.
  - **Expected**: Final summary displays "1 of 2 delivered · 1 declined".

### 4. Mid-Transfer Network Disruption (Kill Wi-Fi on One Device)
- [ ] **Step 4.1**: Send a large video file (>50 MB) to Device B and Device C.
- [ ] **Step 4.2**: While transferring, turn off Wi-Fi on Device C. Leave Device B connected.
  - **Expected**: Device B continues and completes without stalling or aborting.
  - **Expected**: Device C enters "Failed" state after timeout.
  - **Expected**: Session finishes with explicit summary: "1 of 2 delivered · 1 failed".

### 5. Mid-Transfer Cancel on Single Device
- [ ] **Step 5.1**: Send files to Device B and Device C.
- [ ] **Step 5.2**: Open `MultiPeerTransferSheet` on Device A. Tap "Cancel" next to Device C only.
  - **Expected**: Device C's transfer cancels immediately and cleans up partial files.
  - **Expected**: Device B continues streaming uninterrupted.
  - **Expected**: Device C shows "Cancelled" badge and stays visible in sheet for final summary.

### 6. Retry with Modified File Warning
- [ ] **Step 6.1**: After a transfer fails or is declined on Device C, edit or modify one of the source files on Device A.
- [ ] **Step 6.2**: In `MultiPeerTransferSheet`, tap "Retry" on Device C's tile.
  - **Expected**: Warning dialog appears: "File Changed: 1 file has been modified since the first transfer attempt. Send latest version?"
  - **Expected**: Tapping "Confirm" resnapshots and sends the updated file.

### 7. Device Groups with Offline Members
- [ ] **Step 7.1**: Open "Manage Groups" or tap "New Group" pill on HomeScreen.
- [ ] **Step 7.2**: Name the group "Team", select Device B and Device C, tap "Create Group".
- [ ] **Step 7.3**: Turn off Wi-Fi or close Beside on Device C.
- [ ] **Step 7.4**: On Device A, tap the "Team" group pill.
  - **Expected**: Banner/toast appears: "Team: 1 device selected (1 offline)".
  - **Expected**: Online member (Device B) is selected in action bar.
- [ ] **Step 7.5**: Send to group. Final summary shows Device B delivered, Device C recorded as offline/skipped.

### 8. Android Foreground Notification Aggregation
- [ ] **Step 8.1**: On Android sender, initiate a multi-device transfer to 2 devices and background the app.
- [ ] **Step 8.2**: Pull down the Android notification shade.
  - **Expected**: Single aggregated notification: "Beside: Sharing with 2 devices (X MB / Y MB)".
  - **Expected**: Notification stays visible until the last active transfer finishes, then cleanly dismisses.

### 9. Grouped History Backward Compatibility & Expansion
- [ ] **Step 9.1**: Open History screen on Device A.
  - **Expected**: Multi-send session displays as a single consolidated tile: "Sent X files to 2 devices (1 delivered, 1 declined)".
- [ ] **Step 9.2**: Tap the history tile to expand.
  - **Expected**: Expands to reveal individual recipient status rows (Device B: Delivered, Device C: Declined).
- [ ] **Step 9.3**: Older 1:1 transfers in history.json render normally without error.
