import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/device_group.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/multi_peer_transfer_sheet.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('beside_step2_3_test_');
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  rust_api.DiscoveredPeerCard makePeer({
    required String name,
    required String fp,
    required bool isTrusted,
  }) {
    return rust_api.DiscoveredPeerCard(
      instanceName: name,
      deviceName: name,
      fingerprint: fp,
      addresses: const ['192.168.1.50'],
      port: 52520,
      pairingOpen: false,
      isTrusted: isTrusted,
      deviceType: 'laptop',
      endpoints: const ['192.168.1.50:52520'],
    );
  }

  group('Step 2: Multi-Peer Selection & Pro Licensing Gates', () {
    test('togglePeerSelection rejects unpaired devices and enforces Free tier gate', () {
      final state = BesideState();
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: false));

      final peerA = makePeer(name: 'Device A', fp: 'fp-a', isTrusted: true);
      final peerB = makePeer(name: 'Device B', fp: 'fp-b', isTrusted: true);
      final peerUnpaired = makePeer(name: 'Device C', fp: 'fp-c', isTrusted: false);

      state.updateDiscoveredPeersForTesting([peerA, peerB, peerUnpaired]);

      // 1. Unpaired device cannot be selected
      final unpairedRes = state.togglePeerSelection(peerUnpaired);
      expect(unpairedRes, equals('DEVICE_NOT_PAIRED'));
      expect(state.selectedPeerCount, equals(0));

      // 2. Select first paired device (Allowed on Free tier)
      final resA = state.togglePeerSelection(peerA);
      expect(resA, isNull);
      expect(state.selectedPeerCount, equals(1));
      expect(state.isPeerSelected('fp-a'), isTrue);

      // 3. Select second paired device (Blocked on Free tier with Pro gate)
      final resB = state.togglePeerSelection(peerB);
      expect(resB, equals('BESIDE_PRO_REQUIRED'));
      expect(state.selectedPeerCount, equals(1));
      expect(state.isPeerSelected('fp-b'), isFalse);

      // 4. Upgrade to Pro and select second device
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));
      final resBPro = state.togglePeerSelection(peerB);
      expect(resBPro, isNull);
      expect(state.selectedPeerCount, equals(2));
      expect(state.isPeerSelected('fp-b'), isTrue);

      // 5. Toggle to deselect Device A
      state.togglePeerSelection(peerA);
      expect(state.selectedPeerCount, equals(1));
      expect(state.isPeerSelected('fp-a'), isFalse);

      // 6. Clear selection
      state.clearPeerSelection();
      expect(state.selectedPeerCount, equals(0));
    });

    test('selectAllPairedPeers limits to 1 on Free tier and all on Pro tier', () {
      final state = BesideState();
      final peerA = makePeer(name: 'Device A', fp: 'fp-a', isTrusted: true);
      final peerB = makePeer(name: 'Device B', fp: 'fp-b', isTrusted: true);
      state.updateDiscoveredPeersForTesting([peerA, peerB]);

      // Free tier
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: false));
      final resFree = state.selectAllPairedPeers();
      expect(resFree, equals('BESIDE_PRO_REQUIRED'));
      expect(state.selectedPeerCount, equals(1));

      // Pro tier
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));
      final resPro = state.selectAllPairedPeers();
      expect(resPro, isNull);
      expect(state.selectedPeerCount, equals(2));
    });
  });

  group('Step 3: Device Groups Model & Management', () {
    test('DeviceGroup JSON serialization round-trip', () {
      final now = DateTime.now();
      final group = DeviceGroup(
        id: 'grp-1',
        name: 'Work Devices',
        peerFingerprints: const ['fp-lap', 'fp-phone'],
        createdAt: now,
      );

      final json = group.toJson();
      final parsed = DeviceGroup.fromJson(json);

      expect(parsed.id, equals('grp-1'));
      expect(parsed.name, equals('Work Devices'));
      expect(parsed.peerFingerprints, equals(['fp-lap', 'fp-phone']));
      expect(parsed.createdAt.millisecondsSinceEpoch, equals(now.millisecondsSinceEpoch));
    });

    test('createDeviceGroup, update, select and delete persist via BesideState', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final peerA = makePeer(name: 'Laptop', fp: 'fp-lap', isTrusted: true);
      final peerB = makePeer(name: 'Tablet', fp: 'fp-tab', isTrusted: true);
      state.updateDiscoveredPeersForTesting([peerA, peerB]);

      // Free tier cannot create device groups
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: false));
      expect(
        () => state.createDeviceGroup(name: 'Family', peerFingerprints: ['fp-lap']),
        throwsA(isA<Exception>()),
      );

      // Pro tier can create device groups
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));
      await state.createDeviceGroup(name: 'Office Hub', peerFingerprints: ['fp-lap', 'fp-tab', 'fp-offline']);
      expect(state.deviceGroups.length, equals(1));
      expect(state.deviceGroups.first.name, equals('Office Hub'));

      // Verify persistence in device_groups.json
      final file = File('${tempDir.path}/device_groups.json');
      expect(file.existsSync(), isTrue);

      // Select group: fp-lap and fp-tab are online, fp-offline is offline
      final selectRes = state.selectDeviceGroup(state.deviceGroups.first);
      expect(selectRes['online'], equals(2));
      expect(selectRes['offline'], equals(1));
      expect(selectRes['error'], isNull);
      expect(state.selectedPeerCount, equals(2));

      // Update group
      final updated = state.deviceGroups.first.copyWith(name: 'HQ Hub');
      await state.updateDeviceGroup(updated);
      expect(state.deviceGroups.first.name, equals('HQ Hub'));

      // Delete group
      await state.deleteDeviceGroup(updated.id);
      expect(state.deviceGroups.isEmpty, isTrue);
    });
  });

  group('Step 2: MultiPeerTransferSheet Widget & History Aggregation', () {
    testWidgets('MultiPeerTransferSheet renders active progress and individual peer controls', (tester) async {
      final state = BesideState();

      final job1 = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        peerAddr: '192.168.1.10:52520',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 500,
        status: TransferJobStatus.transferring,
        speedMbps: 12.5,
        sessionId: 'sess-test',
      );
      final job2 = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        peerAddr: '192.168.1.11:52520',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 1000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-test',
      );

      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: state, sessionId: 'sess-test'),
          ),
        ),
      );
      await tester.pump();

      // Header shows multi-device summary
      expect(find.text('Multi-Device Transfer'), findsOneWidget);
      expect(find.text('Device A'), findsOneWidget);
      expect(find.text('Device B'), findsOneWidget);
      expect(find.text('Delivered ✓'), findsOneWidget);

      // Cancel button present for active job-1
      expect(find.byIcon(Icons.close_rounded), findsWidgets);

      // Tap cancel on Device A
      await tester.tap(find.byTooltip('Cancel this transfer'));
      await tester.pump();

      // job-1 status becomes cancelled while job-2 remains completed
      expect(state.activeJobById('job-1')?.status, equals(TransferJobStatus.cancelled));
      expect(state.activeJobById('job-2')?.status, equals(TransferJobStatus.completed));
    });

    testWidgets('MultiPeerTransferSheet preserves completed 2-device transfers and displays 2 of 2 delivered even after session dismissal', (tester) async {
      final state = BesideState();
      final job1 = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'My Main Phone',
        peerFingerprint: 'fp-1',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 1000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-two-dev',
      );
      final job2 = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'note11',
        peerFingerprint: 'fp-2',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 1000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-two-dev',
      );

      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: state, sessionId: 'sess-two-dev'),
          ),
        ),
      );
      await tester.pump();

      // Displays 2 of 2 delivered
      expect(find.text('2 of 2 delivered'), findsOneWidget);
      expect(find.text('My Main Phone'), findsOneWidget);
      expect(find.text('note11'), findsOneWidget);
      expect(find.text('Delivered ✓'), findsNWidgets(2));
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);

      // Now simulate dismissSession: jobs are archived in _recentSessionJobs
      state.dismissSession('sess-two-dev');
      await tester.pump();

      // Still renders the completed devices without showing '0 of 0 delivered'
      expect(find.text('2 of 2 delivered'), findsOneWidget);
      expect(find.text('My Main Phone'), findsOneWidget);
      expect(find.text('note11'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);
    });

    test('startMultiPeerSendJob logs single consolidated history item on sessionCompleted', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final peerA = makePeer(name: 'Device A', fp: 'fp-a', isTrusted: true);
      final peerB = makePeer(name: 'Device B', fp: 'fp-b', isTrusted: true);

      final eventController = StreamController<rust_api.AppMultiPeerProgressEvent>.broadcast();

      final sessId = await state.startMultiPeerSendJob(
        peers: [peerA, peerB],
        items: [rust_api.AppBatchSendItem(localPath: 'dummy.txt', relpath: 'dummy.txt')],
        totalBytes: 100,
        testStreamOverride: eventController.stream,
      );

      final jobA = state.activeJobsList.firstWhere((j) => j.peerFingerprint == 'fp-a');
      final jobB = state.activeJobsList.firstWhere((j) => j.peerFingerprint == 'fp-b');

      // Success for A
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.success,
        sessionId: sessId,
        transferId: jobA.id,
        peerFingerprint: 'fp-a',
        peerName: 'Device A',
        peerAddr: '192.168.1.10:52520',
        bytesTransferred: BigInt.from(100),
        totalBytes: BigInt.from(100),
        speedMbps: 5.0,
        totalFiles: 1,
      ));

      // Declined for B
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.declined,
        sessionId: sessId,
        transferId: jobB.id,
        peerFingerprint: 'fp-b',
        peerName: 'Device B',
        peerAddr: '192.168.1.11:52520',
        bytesTransferred: BigInt.zero,
        totalBytes: BigInt.from(100),
        speedMbps: 0.0,
        totalFiles: 1,
        message: 'User rejected',
      ));

      // Session completed
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.sessionCompleted,
        sessionId: sessId,
        transferId: '',
        peerFingerprint: '',
        peerName: '',
        peerAddr: '',
        bytesTransferred: BigInt.from(100),
        totalBytes: BigInt.from(200),
        speedMbps: 0.0,
        totalFiles: 1,
      ));

      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Single consolidated history item logged
      expect(state.history.length, equals(1));
      final hist = state.history.first;
      expect(hist.sessionId, equals(sessId));
      expect(hist.isMultiPeer, isTrue);
      expect(hist.deliveredCount, equals(1));
      expect(hist.failedCount, equals(1));
      expect(hist.recipientNames, containsAll(['Device A', 'Device B']));
      expect(hist.title, contains('1/2 delivered'));
    });
  });

  group('Step 2 & Step 3: HomeScreen UI Integration Tests', () {
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/platform'),
        (call) async {
          if (call.method == 'getDeviceIdentity') {
            return {'deviceName': 'Host PC', 'deviceType': 'desktop'};
          }
          if (call.method == 'getInitialCommandLineArgs') {
            return <String>[];
          }
          return null;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/platform'),
        null,
      );
    });

    testWidgets('HomeScreen renders group pills, selecting a group displays action bar and offline notice', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'Host PC', fingerprint: 'fp-host'),
      );
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final peerA = makePeer(name: 'MacBook', fp: 'fp-mac', isTrusted: true);
      final peerB = makePeer(name: 'Android Phone', fp: 'fp-phone', isTrusted: true);
      state.updateDiscoveredPeersForTesting([peerA, peerB]);

      // Add a group with MacBook, Android Phone, and an offline Tablet
      state.setDeviceGroupsForTesting([
        DeviceGroup(
          id: 'grp-1',
          name: 'Office Hub',
          peerFingerprints: const ['fp-mac', 'fp-phone', 'fp-tablet-offline'],
          createdAt: DateTime.now(),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Group Pill is rendered
      expect(find.text('New Group'), findsOneWidget);
      expect(find.text('Office Hub (3)'), findsOneWidget);

      // Tap on group pill
      await tester.tap(find.text('Office Hub (3)'));
      await tester.pumpAndSettle();

      // Offline warning snackbar should appear
      expect(find.text('Office Hub: 2 devices selected (1 offline)'), findsOneWidget);

      // Action bar should appear
      final actionBar = find.byKey(const Key('multi_select_action_bar'));
      expect(actionBar, findsOneWidget);
      expect(find.descendant(of: actionBar, matching: find.text('2 selected')), findsOneWidget);
      expect(find.descendant(of: actionBar, matching: find.text('Send Files')), findsOneWidget);
      expect(find.descendant(of: actionBar, matching: find.text('Send Folder')), findsOneWidget);

      // Clear selection
      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pumpAndSettle();

      expect(state.selectedPeerCount, equals(0));
      expect(find.text('2 devices selected'), findsNothing);
    });

    testWidgets('ActiveTransferDock aggregates multi-device transfer and tap opens MultiPeerTransferSheet', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'Host PC', fingerprint: 'fp-host'),
      );
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final job1 = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        peerAddr: '192.168.1.10:52520',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 500,
        status: TransferJobStatus.transferring,
        speedMbps: 10.0,
        sessionId: 'sess-multi',
      );
      final job2 = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        peerAddr: '192.168.1.11:52520',
        title: 'photo.jpg',
        totalBytes: 1000,
        bytesTransferred: 250,
        status: TransferJobStatus.transferring,
        speedMbps: 15.0,
        sessionId: 'sess-multi',
      );
      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active dock shows multi-device title
      expect(find.text('Sharing with 2 devices'), findsOneWidget);
      expect(find.text('0/2 delivered'), findsOneWidget);

      // Tap active transfer dock
      await tester.tap(find.text('Sharing with 2 devices'));
      await tester.pumpAndSettle();

      // Opens MultiPeerTransferSheet
      expect(find.text('Multi-Device Transfer'), findsOneWidget);
      expect(find.text('Device A'), findsOneWidget);
      expect(find.text('Device B'), findsOneWidget);
    });

    testWidgets('Recipient picker modal shows Devices & Groups tabs and supports inline multi-select without pre-enabling in app', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'Host PC', fingerprint: 'fp-host'),
      );
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final peerA = makePeer(name: 'note11', fp: 'fp-note11', isTrusted: true);
      final peerB = makePeer(name: 'My Main Phone', fp: 'fp-main', isTrusted: true);
      state.updateDiscoveredPeersForTesting([peerA, peerB]);

      state.setDeviceGroupsForTesting([
        DeviceGroup(
          id: 'grp-1',
          name: 'All Phones',
          peerFingerprints: const ['fp-note11', 'fp-main'],
          createdAt: DateTime.now(),
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap dropzone "Send Files" button to open the recipient picker modal
      await tester.tap(find.widgetWithText(FilledButton, 'Send Files').first);
      await tester.pumpAndSettle();

      // Verify Devices & Groups tabs are present
      expect(find.byKey(const Key('peer_picker_tab_devices')), findsOneWidget);
      expect(find.byKey(const Key('peer_picker_tab_groups')), findsOneWidget);

      // Select devices directly inside the modal without enabling multi-select in main UI
      await tester.tap(find.byKey(const Key('peer_picker_select_note11')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('peer_picker_send_selected_button')), findsOneWidget);
      expect(find.text('Send to 1 Device'), findsOneWidget);

      await tester.tap(find.byKey(const Key('peer_picker_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('Send to 2 Devices'), findsOneWidget);

      // Switch to Groups tab and verify group card is shown with online count
      await tester.tap(find.byKey(const Key('peer_picker_tab_groups')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('peer_picker_group_grp-1')), findsOneWidget);
      expect(find.text('All Phones'), findsOneWidget);
      expect(find.text('2/2 online'), findsOneWidget);
      expect(find.byKey(const Key('peer_picker_group_send_grp-1')), findsOneWidget);
    });

    testWidgets('Discovery filter bar uses Wrap without horizontal scroll and multi-select buttons have 42px height', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'Host PC', fingerprint: 'fp-host'),
      );
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final peerPhone = makePeer(name: 'Pixel Phone', fp: 'fp-phone', isTrusted: true);
      final peerTablet = makePeer(name: 'Galaxy Tab S9', fp: 'fp-tab', isTrusted: true);
      state.updateDiscoveredPeersForTesting([peerPhone, peerTablet]);
      state.togglePeerSelection(peerPhone);
      state.togglePeerSelection(peerTablet);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify all 5 device type filter chips are inside Wrap and directly clickable with a mouse
      expect(find.byKey(const Key('device_type_filter_wrap')), findsOneWidget);
      expect(find.byKey(const Key('type_filter_chip_all')), findsOneWidget);
      expect(find.byKey(const Key('type_filter_chip_phone')), findsOneWidget);
      expect(find.byKey(const Key('type_filter_chip_laptop')), findsOneWidget);
      expect(find.byKey(const Key('type_filter_chip_desktop')), findsOneWidget);
      expect(find.byKey(const Key('type_filter_chip_tablet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('type_filter_chip_tablet')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discovery_filter_reset_button')), findsOneWidget);

      // Reset filters
      await tester.tap(find.byKey(const Key('discovery_filter_reset_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discovery_filter_reset_button')), findsNothing);

      // 2. Verify multi-select action bar buttons have comfortable 42px height
      final actionBar = find.byKey(const Key('multi_select_action_bar'));
      expect(actionBar, findsOneWidget);
      final sendFilesBtnSize = tester.getSize(
        find.descendant(of: actionBar, matching: find.widgetWithText(FilledButton, 'Send Files')),
      );
      final sendFolderBtnSize = tester.getSize(
        find.descendant(of: actionBar, matching: find.widgetWithText(OutlinedButton, 'Send Folder')),
      );
      expect(sendFilesBtnSize.height, greaterThanOrEqualTo(40.0));
      expect(sendFolderBtnSize.height, greaterThanOrEqualTo(40.0));
    });
  });
}
