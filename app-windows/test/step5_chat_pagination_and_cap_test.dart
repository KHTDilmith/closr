import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/constants.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  group('Step 5 Chat Pagination & Message Cap Verification (Windows)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('beside_step5_windows_');
    });

    tearDown(() async {
      for (var i = 0; i < 5; i++) {
        try {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
          break;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    });

    test('Per-peer chat history prunes oldest messages beyond maxChatMessagesPerPeer (500)', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempDir.path,
      );

      const peerFp = 'aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899';
      final baseTime = DateTime(2026, 11, 4, 8, 0, 0);

      for (int i = 1; i <= 525; i++) {
        state.addChatMessage(ChatMessage(
          id: BesideId.generate('msg'),
          conversationFingerprint: peerFp,
          senderFingerprint: peerFp,
          senderName: 'Test Peer',
          isOutgoing: false,
          type: ChatMessageType.text,
          text: 'Msg_$i',
          timestamp: baseTime.add(Duration(seconds: i)),
          status: ChatMessageStatus.delivered,
        ));
      }

      await state.saveChatHistoryForTesting();

      final messages = state.getChatMessages(peerFp);
      expect(messages.length, equals(BesideConstants.maxChatMessagesPerPeer));
      expect(messages.first.text, equals('Msg_26'));
      expect(messages.last.text, equals('Msg_525'));
      state.dispose();
    });

    testWidgets('ChatScreen slices initial view to latest 50 messages and loads older on scroll-to-top',
        (WidgetTester tester) async {
      final state = BesideState();

      const peerFp = '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff';
      final peer = const rust_api.DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Windows Laptop',
        fingerprint: peerFp,
        addresses: ['192.168.1.50'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'laptop',
        endpoints: ['192.168.1.50:61734'],
      );
      state.injectManualPeer(peer);

      final baseTime = DateTime(2026, 11, 4, 8, 0, 0);
      for (int i = 1; i <= 90; i++) {
        state.addChatMessage(ChatMessage(
          id: BesideId.generate('msg'),
          conversationFingerprint: peerFp,
          senderFingerprint: peerFp,
          senderName: 'Windows Laptop',
          isOutgoing: false,
          type: ChatMessageType.text,
          text: 'HistoryItem_${i.toString().padLeft(3, '0')}',
          timestamp: baseTime.add(Duration(minutes: i)),
          status: ChatMessageStatus.delivered,
        ));
      }

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            state: state,
            peer: peer,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Verify ListView.builder initially has itemCount == 50 (out of 90)
      final listViewInitial = tester.widget<ListView>(find.byType(ListView).first);
      final delegateInitial = listViewInitial.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateInitial.estimatedChildCount, equals(50));

      // Scroll to top to trigger _onScroll pagination (+50 -> 90 total)
      final scrollableFinder = find.byType(Scrollable).first;
      final scrollableState = tester.state<ScrollableState>(scrollableFinder);
      scrollableState.position.jumpTo(scrollableState.position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));

      final listViewAfterScroll = tester.widget<ListView>(find.byType(ListView).first);
      final delegateAfterScroll = listViewAfterScroll.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateAfterScroll.estimatedChildCount, equals(90));
    });
  });
}
