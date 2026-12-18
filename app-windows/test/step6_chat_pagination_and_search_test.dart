import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/models/device_group.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/screens/group_chat_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  group('Step 6 Chat Pagination, Scroll Stability, and Full Search (Windows)', () {
    const peerFp = '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff';
    const peer = rust_api.DiscoveredPeerCard(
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

    testWidgets('ChatScreen with 500 messages shows 50 at first, loads 50 more on scroll up, search finds old message, and incoming message appends at bottom',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      state.injectManualPeer(peer);

      final baseTime = DateTime(2026, 11, 4, 8, 0, 0);
      for (int i = 1; i <= 500; i++) {
        state.addChatMessage(ChatMessage(
          id: BesideId.generate('msg'),
          conversationFingerprint: peerFp,
          senderFingerprint: peerFp,
          senderName: 'Windows Laptop',
          isOutgoing: false,
          type: ChatMessageType.text,
          text: 'HistoryMsg_${i.toString().padLeft(3, '0')}',
          timestamp: baseTime.add(Duration(seconds: i)),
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

      // 1. Initial view must show exactly newest 50 messages (out of 500)
      final listViewFinder = find.byWidgetPredicate(
        (w) => w is ListView && w.controller != null,
      );
      expect(listViewFinder, findsOneWidget);

      final listViewInitial = tester.widget<ListView>(listViewFinder);
      final delegateInitial = listViewInitial.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateInitial.estimatedChildCount, equals(50));
      expect(find.descendant(of: listViewFinder, matching: find.text('HistoryMsg_500')), findsOneWidget);
      expect(find.descendant(of: listViewFinder, matching: find.text('HistoryMsg_015')), findsNothing); // Old message not loaded in 50

      // 2. Scroll up near top to trigger pagination (+50 -> 100)
      final scrollableFinder = find.descendant(of: listViewFinder, matching: find.byType(Scrollable)).first;
      final scrollableState = tester.state<ScrollableState>(scrollableFinder);
      scrollableState.position.jumpTo(scrollableState.position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));

      final listViewAfterScroll = tester.widget<ListView>(listViewFinder);
      final delegateAfterScroll = listViewAfterScroll.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateAfterScroll.estimatedChildCount, equals(100));

      // 3. Search must cover ALL 500 messages, including old messages like #15
      final searchButton = find.byTooltip('Search conversation').first;
      await tester.tap(searchButton);
      await tester.pump(const Duration(milliseconds: 100));

      final searchField = find.widgetWithText(TextField, 'Search messages and files...');
      expect(searchField, findsOneWidget);
      await tester.enterText(searchField, 'historymsg_015');
      await tester.pump(const Duration(milliseconds: 150));

      // Match found across all 500 messages
      expect(find.text('1 of 1'), findsOneWidget);

      // 4. Close search and verify incoming message appears at the bottom
      final closeSearchButton = find.byIcon(Icons.close_rounded).first;
      await tester.tap(closeSearchButton);
      await tester.pump(const Duration(milliseconds: 100));

      // Dispatch new incoming message
      state.addChatMessage(ChatMessage(
        id: BesideId.generate('msg'),
        conversationFingerprint: peerFp,
        senderFingerprint: peerFp,
        senderName: 'Windows Laptop',
        isOutgoing: false,
        type: ChatMessageType.text,
        text: 'NewIncomingMessage_AtBottom',
        timestamp: DateTime.now(),
        status: ChatMessageStatus.delivered,
      ));
      await tester.pump(const Duration(milliseconds: 100));

      // Scroll to bottom to view the newly appended message
      scrollableState.position.jumpTo(scrollableState.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.descendant(of: listViewFinder, matching: find.text('NewIncomingMessage_AtBottom')), findsOneWidget);
      state.dispose();
    });

    testWidgets('GroupChatScreen with 500 messages shows 50 at first, loads 50 more on scroll, and appends incoming message',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      state.injectManualPeer(peer);

      final group = DeviceGroup(
        id: 'group_test_pagination',
        name: 'Work Devices Group',
        peerFingerprints: [peerFp],
        createdAt: DateTime(2026, 11, 1),
      );
      state.setDeviceGroupsForTesting([group]);

      final baseTime = DateTime(2026, 11, 4, 8, 0, 0);
      for (int i = 1; i <= 500; i++) {
        state.addChatMessage(ChatMessage(
          id: BesideId.generate('grp_msg'),
          conversationFingerprint: group.id,
          senderFingerprint: peerFp,
          senderName: 'Windows Laptop',
          isOutgoing: false,
          type: ChatMessageType.text,
          text: 'GroupMsg_${i.toString().padLeft(3, '0')}',
          timestamp: baseTime.add(Duration(seconds: i)),
          status: ChatMessageStatus.delivered,
        ));
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GroupChatScreen(
            state: state,
            group: group,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 1. Initial view shows newest 50 messages
      final listViewFinder = find.byWidgetPredicate(
        (w) => w is ListView && w.controller != null,
      );
      expect(listViewFinder, findsOneWidget);

      final listViewInitial = tester.widget<ListView>(listViewFinder);
      final delegateInitial = listViewInitial.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateInitial.estimatedChildCount, equals(50));
      expect(find.descendant(of: listViewFinder, matching: find.text('GroupMsg_500')), findsOneWidget);

      // 2. Scroll to top loads 50 more -> 100
      final scrollableFinder = find.descendant(of: listViewFinder, matching: find.byType(Scrollable)).first;
      final scrollableState = tester.state<ScrollableState>(scrollableFinder);
      scrollableState.position.jumpTo(scrollableState.position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));

      final listViewAfterScroll = tester.widget<ListView>(listViewFinder);
      final delegateAfterScroll = listViewAfterScroll.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateAfterScroll.estimatedChildCount, equals(100));

      // 3. New incoming group message appears at bottom
      state.addChatMessage(ChatMessage(
        id: BesideId.generate('grp_msg'),
        conversationFingerprint: group.id,
        senderFingerprint: peerFp,
        senderName: 'Windows Laptop',
        isOutgoing: false,
        type: ChatMessageType.text,
        text: 'GroupIncoming_AtBottom',
        timestamp: DateTime.now(),
        status: ChatMessageStatus.delivered,
      ));
      await tester.pump(const Duration(milliseconds: 100));

      // Scroll to bottom to view the newly appended message
      scrollableState.position.jumpTo(scrollableState.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.descendant(of: listViewFinder, matching: find.text('GroupIncoming_AtBottom')), findsOneWidget);
      state.dispose();
    });
  });
}
