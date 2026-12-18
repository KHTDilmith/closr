import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/screens/chat_screen.dart';
import 'package:app_android/screens/settings_sheet.dart';
import 'package:app_android/src/rust/api/app_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempConfigDir;

  setUp(() {
    tempConfigDir = Directory.systemTemp.createTempSync('beside_step8_android_test_');
  });

  tearDown(() {
    try {
      if (tempConfigDir.existsSync()) {
        tempConfigDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('Step 8: Local Peer Block / Mute & Incoming Cooldown (Android)', () {
    test('Blocking a peer hides it from discoveredPeers and unblocking restores it immediately', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempConfigDir.path);

      const fp = 'aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899';
      state.recordPeerPresenceForTesting(
        fingerprint: fp,
        deviceName: 'Noisy Laptop',
        address: '192.168.1.50',
        port: 61734,
      );

      expect(state.discoveredPeers.any((p) => p.fingerprint == fp), isTrue);
      expect(state.isPeerBlocked(fp), isFalse);

      await state.blockPeer(fp, deviceName: 'Noisy Laptop');
      expect(state.isPeerBlocked(fp), isTrue);
      expect(state.discoveredPeers.any((p) => p.fingerprint == fp), isFalse);
      expect(state.blockedPeers.length, equals(1));
      expect(state.blockedPeers.first.deviceName, equals('Noisy Laptop'));

      await state.unblockPeer(fp);
      expect(state.isPeerBlocked(fp), isFalse);
      expect(state.discoveredPeers.any((p) => p.fingerprint == fp), isTrue);
    });

    test('Blocked peers persist to settings.json and reload across restarts', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempConfigDir.path);

      const fp1 = '1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff';
      const fp2 = 'ffff0000eeeeddddccccbbbbaaaa999988887777666655554444333322221111';

      await state.blockPeer(fp1, deviceName: 'Spammer Phone');
      await state.blockPeer(fp2, deviceName: 'Public Kiosk');

      final restarted = BesideState();
      await restarted.reloadSettingsForTesting(tempConfigDir.path);

      expect(restarted.isPeerBlocked(fp1), isTrue);
      expect(restarted.isPeerBlocked(fp2), isTrue);
      expect(restarted.blockedPeers.length, equals(2));

      await restarted.clearAllBlockedPeers();
      expect(restarted.blockedPeers.isEmpty, isTrue);
      expect(restarted.isPeerBlocked(fp1), isFalse);
    });

    test('Incoming transfer requests from blocked peer are auto-declined without queuing', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempConfigDir.path);

      const blockedFp = 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef';
      await state.blockPeer(blockedFp, deviceName: 'Rogue Sender');

      const incomingEvent = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'tx_blocked_01',
        peerDeviceName: 'Rogue Sender',
        peerFingerprint: blockedFp,
        fileName: 'malware.zip',
        fileSize: null,
        isTrusted: true,
        autoAccepted: true,
      );

      expect(state.shouldAutoAcceptIncomingEvent(incomingEvent), isFalse);
      await state.handleIncomingTransferEvent(incomingEvent);
      expect(state.pendingIncomingTransfers.isEmpty, isTrue);
      expect(state.activeIncomingTransfer, isNull);
      expect(state.activeJob, isNull);
    });

    test('Blocking a peer immediately dismisses any pending incoming transfer from that peer', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempConfigDir.path);

      const spamFp = 'cafebabecafebabecafebabecafebabecafebabecafebabecafebabecafebabe';
      const pendingEvent = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'tx_pending_spam',
        peerDeviceName: 'Cafe Spammer',
        peerFingerprint: spamFp,
        fileName: 'photo.jpg',
      );

      await state.enqueueIncomingTransferRequest(pendingEvent);
      expect(state.pendingIncomingTransfers.length, equals(1));

      await state.blockPeer(spamFp, deviceName: 'Cafe Spammer');
      expect(state.pendingIncomingTransfers.isEmpty, isTrue);
    });

    test('Repeatedly declining incoming transfers triggers 5-minute cooldown and suppresses spam', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempConfigDir.path);

      const peerFp = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

      // 1st request -> user declines
      await state.enqueueIncomingTransferRequest(const ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'tx_decline_1',
        peerDeviceName: 'Persistent Peer',
        peerFingerprint: peerFp,
        fileName: 'file1.txt',
      ));
      expect(state.pendingIncomingTransfers.length, equals(1));
      await state.confirmIncomingTransfer('tx_decline_1', false);
      expect(state.isPeerInCooldown(peerFp), isFalse);

      // 2nd request -> user declines -> triggers cooldown (maxDeclinesBeforeCooldown == 2)
      await state.enqueueIncomingTransferRequest(const ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'tx_decline_2',
        peerDeviceName: 'Persistent Peer',
        peerFingerprint: peerFp,
        fileName: 'file2.txt',
      ));
      expect(state.pendingIncomingTransfers.length, equals(1));
      await state.confirmIncomingTransfer('tx_decline_2', false);
      expect(state.isPeerInCooldown(peerFp), isTrue);
      expect(state.remainingCooldownForPeer(peerFp), isNotNull);

      // 3rd request during cooldown -> suppressed automatically!
      await state.handleIncomingTransferEvent(const ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'tx_decline_3',
        peerDeviceName: 'Persistent Peer',
        peerFingerprint: peerFp,
        fileName: 'file3.txt',
      ));
      expect(state.pendingIncomingTransfers.isEmpty, isTrue);

      // After 6 minutes, cooldown expires automatically
      final futureTime = DateTime.now().add(const Duration(minutes: 6));
      expect(state.isPeerInCooldown(peerFp, now: futureTime), isFalse);
    });

    testWidgets('ChatScreen allows blocking and unblocking peer via menu and banner', (tester) async {
      final state = BesideState();

      const peer = DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Office Tablet',
        fingerprint: 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
        addresses: ['192.168.1.88'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_blocked_peer_banner')), findsNothing);

      // Tap more options button
      await tester.tap(find.byKey(const Key('chat_more_options_button')));
      await tester.pumpAndSettle();

      expect(find.text('Block Device'), findsOneWidget);
      await tester.tap(find.text('Block Device'));
      await tester.pumpAndSettle();

      // Confirm block dialog
      expect(find.text('Block Office Tablet?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_block_peer_button')));
      await tester.pumpAndSettle();

      expect(state.isPeerBlocked(peer.fingerprint), isTrue);
      expect(find.byKey(const Key('chat_blocked_peer_banner')), findsOneWidget);

      // Unblock from banner
      await tester.tap(find.byKey(const Key('chat_unblock_peer_button')));
      await tester.pumpAndSettle();

      expect(state.isPeerBlocked(peer.fingerprint), isFalse);
      expect(find.byKey(const Key('chat_blocked_peer_banner')), findsNothing);
    });

    testWidgets('SettingsSheet displays Blocked Devices and allows unblocking', (tester) async {
      final state = BesideState();
      const blockedFp = '99887766554433221100ffeeddccbbaa99887766554433221100ffeeddccbbaa';
      await state.blockPeer(blockedFp, deviceName: 'Blocked Phone');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(state: state, initialTab: 2),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('BLOCKED DEVICES'));
      expect(find.text('BLOCKED DEVICES'), findsOneWidget);
      expect(find.text('Blocked Phone'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('unblock_peer_$blockedFp')));
      await tester.tap(find.byKey(const Key('unblock_peer_$blockedFp')));
      await tester.pumpAndSettle();

      expect(state.isPeerBlocked(blockedFp), isFalse);
      expect(find.text('No Blocked Devices'), findsOneWidget);
    });
  });
}
