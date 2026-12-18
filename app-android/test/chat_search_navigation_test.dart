import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/chat_message.dart';
import 'package:app_android/screens/chat_screen.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chat search arrow navigation cycles matches and updates counter (Android)', (tester) async {
    final state = BesideState();
    const peer = DiscoveredPeerCard(
      instanceName: 'test_peer',
      deviceName: 'Test Phone',
      fingerprint: 'fp_search_nav_test',
      addresses: ['192.168.1.100'],
      port: 61734,
      pairingOpen: false,
      isTrusted: true,
    );
    state.injectManualPeer(peer);

    // Seed 5 messages where 3 match "notes"
    state.addChatMessage(
      ChatMessage(
        id: 'msg_1',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'Sender',
        type: ChatMessageType.text,
        text: 'First meeting notes',
        timestamp: DateTime.now().subtract(const Duration(minutes: 10)),
        isOutgoing: false,
      ),
    );
    state.addChatMessage(
      ChatMessage(
        id: 'msg_2',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'Sender',
        type: ChatMessageType.text,
        text: 'Lunch break',
        timestamp: DateTime.now().subtract(const Duration(minutes: 8)),
        isOutgoing: false,
      ),
    );
    state.addChatMessage(
      ChatMessage(
        id: 'msg_3',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'Sender',
        type: ChatMessageType.text,
        text: 'Review project notes',
        timestamp: DateTime.now().subtract(const Duration(minutes: 6)),
        isOutgoing: false,
      ),
    );
    state.addChatMessage(
      ChatMessage(
        id: 'msg_4',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'Sender',
        type: ChatMessageType.text,
        text: 'Weekend plan',
        timestamp: DateTime.now().subtract(const Duration(minutes: 4)),
        isOutgoing: false,
      ),
    );
    state.addChatMessage(
      ChatMessage(
        id: 'msg_5',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'Sender',
        type: ChatMessageType.text,
        text: 'Final release notes',
        timestamp: DateTime.now().subtract(const Duration(minutes: 2)),
        isOutgoing: false,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          state: state,
          peer: peer,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify messages rendered
    expect(find.text('First meeting notes'), findsOneWidget);
    expect(find.text('Final release notes'), findsOneWidget);

    // Open search
    final searchButton = find.byIcon(Icons.search_rounded);
    expect(searchButton, findsOneWidget);
    await tester.tap(searchButton);
    await tester.pumpAndSettle();

    // Enter query 'notes'
    final searchField = find.byType(TextField).first;
    await tester.enterText(searchField, 'notes');
    await tester.pumpAndSettle();

    // Verify match counter
    expect(find.text('1 of 3'), findsOneWidget);

    // Tap down arrow -> '2 of 3'
    final downArrow = find.byIcon(Icons.keyboard_arrow_down_rounded);
    expect(downArrow, findsOneWidget);
    await tester.tap(downArrow);
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);

    // Tap down arrow -> '3 of 3'
    await tester.tap(downArrow);
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);

    // Tap down arrow -> wraps to '1 of 3'
    await tester.tap(downArrow);
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);

    // Tap up arrow -> wraps backwards to '3 of 3'
    final upArrow = find.byIcon(Icons.keyboard_arrow_up_rounded);
    expect(upArrow, findsOneWidget);
    await tester.tap(upArrow);
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);

    // Tap close button -> search bar dismissed
    final closeButton = find.byIcon(Icons.close_rounded);
    expect(closeButton, findsOneWidget);
    await tester.tap(closeButton);
    await tester.pumpAndSettle();

    expect(find.text('3 of 3'), findsNothing);
  });
}
