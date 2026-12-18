import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/models/device_group.dart';
import 'package:app_windows/screens/conversations_screen.dart';
import 'package:app_windows/screens/group_chat_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  group('Device Group Chat & Management Tests', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('beside_group_chat_test_');
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    rust_api.DiscoveredPeerCard createMockPeer({
      required String name,
      required String fp,
      bool isOnline = true,
      bool isTrusted = true,
    }) {
      return rust_api.DiscoveredPeerCard(
        instanceName: name,
        deviceName: name,
        fingerprint: fp,
        addresses: const ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: isTrusted,
        deviceType: 'phone',
        endpoints: const ['192.168.1.100:61734'],
      );
    }

    test('BesideState: group online count, membership edit, rename and message helpers', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path);
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      const fp1 = 'peer_fp_1';
      const fp2 = 'peer_fp_2';
      const fp3 = 'peer_fp_3';

      final peer1 = createMockPeer(name: 'Phone 1', fp: fp1);

      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(fingerprint: fp1, deviceName: 'Phone 1', pairedAt: BigInt.zero),
        rust_api.TrustedPeer(fingerprint: fp2, deviceName: 'Tablet 2', pairedAt: BigInt.zero),
        rust_api.TrustedPeer(fingerprint: fp3, deviceName: 'Laptop 3', pairedAt: BigInt.zero),
      ]);
      state.updateDiscoveredPeersForTesting([peer1]); // only peer1 is online

      await state.createDeviceGroup(
        name: 'Work Devices',
        peerFingerprints: [fp1, fp2],
      );

      expect(state.deviceGroups.length, 1);
      final group = state.deviceGroups.first;
      expect(group.name, 'Work Devices');
      expect(group.peerFingerprints, [fp1, fp2]);

      // Online count check: 1 online (peer1), 1 offline (peer2)
      expect(state.getGroupOnlineCount(group), 1);
      final onlinePeers = state.getGroupOnlinePeers(group);
      expect(onlinePeers.length, 1);
      expect(onlinePeers.first.fingerprint, fp1);

      // Add device to group
      await state.addDeviceToGroup(group.id, fp3);
      final updatedGroup = state.deviceGroups.first;
      expect(updatedGroup.peerFingerprints, [fp1, fp2, fp3]);

      // Remove device from group
      await state.removeDeviceFromGroup(group.id, fp2);
      final groupAfterRemove = state.deviceGroups.first;
      expect(groupAfterRemove.peerFingerprints, [fp1, fp3]);

      // Rename group
      await state.renameDeviceGroup(group.id, 'Core Team');
      expect(state.deviceGroups.first.name, 'Core Team');

      // Send text message into group
      // Adding chat message directly to group conversation
      state.addChatMessage(ChatMessage(
        id: 'group-msg-1',
        conversationFingerprint: group.id,
        senderFingerprint: 'local',
        senderName: 'You',
        isOutgoing: true,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Hello team!',
        status: ChatMessageStatus.delivered,
      ));

      final msgs = state.getChatMessages(group.id);
      expect(msgs.length, 1);
      expect(msgs.first.text, 'Hello team!');
      expect(msgs.first.isOutgoing, isTrue);
      expect(msgs.first.status, ChatMessageStatus.delivered);

      expect(state.getLastMessageForGroup(group.id)?.text, 'Hello team!');

      state.dispose();
    });

    testWidgets('ConversationsScreen renders Device Groups and navigates to GroupChatScreen', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      const fp1 = 'peer_fp_1';
      const fp2 = 'peer_fp_2';
      final peer1 = createMockPeer(name: 'Pixel 8', fp: fp1);
      final peer2 = createMockPeer(name: 'Galaxy Tab', fp: fp2);

      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(fingerprint: fp1, deviceName: 'Pixel 8', pairedAt: BigInt.zero),
        rust_api.TrustedPeer(fingerprint: fp2, deviceName: 'Galaxy Tab', pairedAt: BigInt.zero),
      ]);
      state.updateDiscoveredPeersForTesting([peer1, peer2]); // 2/2 online

      final group = DeviceGroup(
        id: 'grp-test-2',
        name: 'Design Team',
        peerFingerprints: [fp1, fp2],
        createdAt: DateTime.now(),
      );
      state.setDeviceGroupsForTesting([group]);

      await tester.pumpWidget(
        MaterialApp(
          home: ConversationsScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Check header and group tile
      expect(find.text('Chats & Messages'), findsOneWidget);
      expect(find.text('DEVICE GROUPS (1)'), findsOneWidget);
      expect(find.text('Design Team'), findsOneWidget);
      expect(find.text('2/2 online'), findsOneWidget);

      // Tap group item to open GroupChatScreen
      await tester.tap(find.byKey(Key('conversation_group_item_${state.deviceGroups.first.id}')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(GroupChatScreen), findsOneWidget);
      expect(find.text('Design Team'), findsWidgets);
      expect(find.text('2 devices · 2 online'), findsOneWidget);
      expect(find.byKey(const Key('group_chat_input')), findsOneWidget);

      state.dispose();
    });

    testWidgets('ConversationsScreen New Group modal creates group and opens chat', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      const fp1 = 'peer_fp_1';
      final peer1 = createMockPeer(name: 'Pixel 8', fp: fp1);
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(fingerprint: fp1, deviceName: 'Pixel 8', pairedAt: BigInt.zero),
      ]);
      state.updateDiscoveredPeersForTesting([peer1]);

      await tester.pumpWidget(
        MaterialApp(
          home: ConversationsScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Tap New Group button in app bar
      await tester.tap(find.byKey(const Key('conversations_new_group_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('New Device Group'), findsOneWidget);
      expect(find.byKey(const Key('create_group_name_input')), findsOneWidget);

      // Enter group name
      await tester.enterText(find.byKey(const Key('create_group_name_input')), 'Studio Group');
      await tester.pump();

      // Select device checkbox
      await tester.tap(find.byKey(Key('create_group_peer_checkbox_$fp1')));
      await tester.pump();

      // Submit
      await tester.tap(find.byKey(const Key('create_group_submit_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(state.deviceGroups.any((g) => g.name == 'Studio Group'), isTrue);
      expect(find.byType(GroupChatScreen), findsOneWidget);

      state.dispose();
    });

    testWidgets('GroupChatScreen shows offline banner, group info, rename and remove device', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      const fp1 = 'peer_fp_1';
      const fp2 = 'peer_fp_2';
      final peer1 = createMockPeer(name: 'Pixel 8', fp: fp1);
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(fingerprint: fp1, deviceName: 'Pixel 8', pairedAt: BigInt.zero),
        rust_api.TrustedPeer(fingerprint: fp2, deviceName: 'Galaxy Tab', pairedAt: BigInt.zero),
      ]);
      state.updateDiscoveredPeersForTesting([peer1]); // peer2 is offline!

      final group = DeviceGroup(
        id: 'grp-test-1',
        name: 'Mobile Fleet',
        peerFingerprints: [fp1, fp2],
        createdAt: DateTime.now(),
      );
      state.setDeviceGroupsForTesting([group]);

      // Add incoming message in group from Pixel 8
      state.addChatMessage(ChatMessage(
        id: 'msg-incoming-1',
        conversationFingerprint: group.id,
        senderFingerprint: fp1,
        senderName: 'Pixel 8',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Sync complete on mobile',
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: GroupChatScreen(state: state, group: group),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify header and offline banner
      expect(find.text('Mobile Fleet'), findsOneWidget);
      expect(find.text('2 devices · 1 online'), findsOneWidget);
      expect(find.textContaining('1 of 2 devices offline'), findsOneWidget);

      // Verify incoming message rendered with sender device name in bold accent
      expect(find.text('Pixel 8'), findsOneWidget);
      expect(find.text('Sync complete on mobile'), findsOneWidget);

      // Open Group Info modal
      await tester.tap(find.byKey(const Key('group_info_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('GROUP DEVICES (2)'), findsOneWidget);
      expect(find.text('Galaxy Tab'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);

      // Test Rename Group
      await tester.tap(find.byKey(const Key('group_rename_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Rename Group'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('group_rename_input')), 'HQ Fleet');
      await tester.pump();
      await tester.tap(find.byKey(const Key('group_rename_submit_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(state.deviceGroups.first.name, 'HQ Fleet');

      // Test Remove Device from group
      await tester.tap(find.byKey(Key('group_remove_member_$fp2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Remove Galaxy Tab?'), findsOneWidget);
      await tester.tap(find.byKey(Key('confirm_remove_device_button_$fp2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(state.deviceGroups.first.peerFingerprints, [fp1]);
      expect(find.text('GROUP DEVICES (1)'), findsOneWidget);

      state.dispose();
    });

    test('Cross-device group sync: creating, renaming, modifying, and deleting a group syncs across member devices', () async {
      final creatorState = BesideState();
      creatorState.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'Creator PC', fingerprint: 'fp_creator'),
      );
      creatorState.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final member1State = BesideState();
      member1State.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'My Main Phone', fingerprint: 'fp_phone1'),
      );
      member1State.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      final member2State = BesideState();
      member2State.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'note11', fingerprint: 'fp_note11'),
      );
      member2State.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: true));

      // Wire creator's group control broadcasts directly into member1 and member2
      final Map<String, BesideState> memberStates = {
        'fp_phone1': member1State,
        'fp_note11': member2State,
      };
      creatorState.onGroupControlSentForTesting = (payload, recipientFps) {
        for (final fp in recipientFps) {
          final target = memberStates[fp];
          if (target != null) {
            target.applyIncomingGroupSyncMap(payload, senderFingerprint: 'fp_creator');
          }
        }
      };

      // 1. Creator creates group with fp_phone1 and fp_note11
      await creatorState.createDeviceGroup(
        name: 'My devices',
        peerFingerprints: ['fp_phone1', 'fp_note11'],
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Verify both member devices automatically have the group with the other members (including creator!)
      expect(member1State.deviceGroups.length, 1);
      expect(member1State.deviceGroups.first.name, 'My devices');
      expect(
        member1State.deviceGroups.first.peerFingerprints.toSet(),
        equals({'fp_creator', 'fp_note11'}),
      );

      expect(member2State.deviceGroups.length, 1);
      expect(member2State.deviceGroups.first.name, 'My devices');
      expect(
        member2State.deviceGroups.first.peerFingerprints.toSet(),
        equals({'fp_creator', 'fp_phone1'}),
      );

      // 2. Creator renames the group -> both members see the new name
      final groupId = creatorState.deviceGroups.first.id;
      await creatorState.renameDeviceGroup(groupId, 'Studio Team');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(member1State.deviceGroups.first.name, 'Studio Team');
      expect(member2State.deviceGroups.first.name, 'Studio Team');

      // 3. Creator removes fp_note11 -> note11 removes the group locally, phone1 updates members
      await creatorState.removeDeviceFromGroup(groupId, 'fp_note11');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(member2State.deviceGroups, isEmpty);
      expect(member1State.deviceGroups.first.peerFingerprints, equals(['fp_creator']));

      // 4. Creator deletes the group -> phone1 also removes the group
      await creatorState.deleteDeviceGroup(groupId);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(member1State.deviceGroups, isEmpty);

      creatorState.dispose();
      member1State.dispose();
      member2State.dispose();
    });

    test('Incoming group message envelope auto-upserts group and routes message to group conversation', () async {
      final receiverState = BesideState();
      receiverState.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(deviceName: 'My Main Phone', fingerprint: 'fp_phone1'),
      );

      const groupId = 'grp-synced-99';
      final wirePayload = '__beside_group_msg__:{"groupId":"$groupId","group":{"id":"$groupId","name":"Shared Group","iconName":"group","allMembers":["fp_creator","fp_phone1","fp_note11"],"createdAt":"2026-11-11T12:00:00.000Z","updatedAt":"2026-11-11T12:00:00.000Z"},"text":"Hello everyone in group!"}';

      await receiverState.handleTransferCompletedEvent(
        rust_api.ListenerEvent(
          eventType: rust_api.ListenerEventType.transferCompleted,
          transferId: 'tx-grp-msg-1',
          peerFingerprint: 'fp_creator',
          peerDeviceName: 'Creator PC',
          fileName: 'Direct Message',
          message: wirePayload,
          isTrusted: true,
        ),
      );

      // Group was automatically created on receiver
      expect(receiverState.deviceGroups.any((g) => g.id == groupId), isTrue);
      final syncedGroup = receiverState.deviceGroups.firstWhere((g) => g.id == groupId);
      expect(syncedGroup.name, 'Shared Group');
      expect(syncedGroup.peerFingerprints.toSet(), equals({'fp_creator', 'fp_note11'}));

      // Message was routed to groupId conversation (not 1:1 fp_creator) with clean text
      final groupMessages = receiverState.getChatMessages(groupId);
      expect(groupMessages.length, 1);
      expect(groupMessages.first.text, 'Hello everyone in group!');
      expect(groupMessages.first.senderName, 'Creator PC');

      receiverState.dispose();
    });

    test('Group wire envelopes are unwrapped in toast previews and group control packets are not queued', () async {
      final state = BesideState();
      const groupId = 'grp-1794518718947494-00000a';
      final wireGroupMsg =
          '__beside_group_msg__:{"groupId":"$groupId","group":{"id":"$groupId","name":"Workstations","iconName":"group","allMembers":["fp_a","fp_b"]},"text":"Hey team!"}';

      final event = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'rx-grp-preview-1',
        peerFingerprint: 'fp_a',
        peerDeviceName: 'Laptop',
        fileName: 'Direct Message',
        message: wireGroupMsg,
      );
      // Default privacy mode hides preview text but uses unwrapped char count (9 chars for "Hey team!")
      final hiddenPreview = state.formatIncomingToastBody(event);
      expect(hiddenPreview, '[Workstations] New text message (9 chars)');
      expect(hiddenPreview.contains('__beside_group_msg__'), isFalse);

      await state.setHideMessagePreviews(false);
      final preview = state.formatIncomingToastBody(event);
      expect(preview, '[Workstations] Hey team!');
      expect(preview.contains('__beside_group_msg__'), isFalse);

      final ctrlEvent = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'rx-grp-ctrl-1',
        peerFingerprint: 'fp_a',
        peerDeviceName: 'Laptop',
        fileName: 'Direct Message',
        message: '__beside_group_ctrl__:{"action":"upsert","groupId":"$groupId"}',
      );
      await state.handleIncomingTransferEvent(ctrlEvent);
      expect(state.pendingIncomingTransfers, isEmpty);

      state.dispose();
    });

    testWidgets('Free device attempting to send in GroupChatScreen opens Pro upgrade dialog instead of bottom error', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(const rust_api.AppLicenseInfo(isPro: false));
      final group = DeviceGroup(
        id: 'grp-free-test',
        name: 'Synced Group',
        peerFingerprints: ['fp_pro_owner'],
        createdAt: DateTime.now(),
      );
      state.setDeviceGroupsForTesting([group]);

      await tester.pumpWidget(
        MaterialApp(
          home: GroupChatScreen(state: state, group: group),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final textField = find.byType(TextField).last;
      await tester.enterText(textField, 'Hello group');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Could not send to group'), findsNothing);
      expect(find.textContaining('Pro'), findsWidgets);

      state.dispose();
    });
  });
}
