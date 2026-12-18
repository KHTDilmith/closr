import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/screens/pairing_sheet.dart';
import 'package:app_android/src/rust/api/app_api.dart';

// Mock BesideState for testing widget interactions and state transitions
class FakeBesideState extends BesideState {
  String? lastConfirmedSessionId;
  bool? lastConfirmedValue;
  bool? lastIsIdentityReplacementDecline;
  ListenerEvent? _fakeActivePairing;

  @override
  ListenerEvent? get activeIncomingPairing => _fakeActivePairing;

  void setActivePairingForTest(ListenerEvent? event) {
    _fakeActivePairing = event;
    notifyListeners();
  }

  @override
  Future<void> confirmIncomingPairing(
    String sessionId,
    bool confirmed, {
    bool isIdentityReplacementDecline = false,
  }) async {
    lastConfirmedSessionId = sessionId;
    lastConfirmedValue = confirmed;
    lastIsIdentityReplacementDecline = isIdentityReplacementDecline;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Pairing Sheet State Machine & Security Tests', () {
    testWidgets('Prominently displays 8-digit SAS code with 4-space-4 formatting',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'test-session-123',
        peerFingerprint: 'abcd1234ef567890abcd1234ef567890abcd1234ef567890abcd1234ef567890',
        peerDeviceName: 'Peer Laptop',
        sasCode: '12345678',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify SAS title
      expect(find.text('COMPARE 8-DIGIT SECURITY CODE'), findsOneWidget);

      // Verify formatted 8-digit code (1234  5678)
      expect(find.text('1234  5678'), findsOneWidget);

      // Verify peer name and SPKI fingerprint preview
      expect(find.text('Peer Laptop'), findsOneWidget);
      expect(find.textContaining('SPKI: abcd1234ef567890'), findsOneWidget);

      // Verify SAS confirmation checkbox text exists
      expect(find.text('I compared the codes on both screens and they match.'), findsOneWidget);

      // Verify Confirm and Decline buttons exist
      expect(find.text('Confirm Match'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
    });

    testWidgets('User must check SAS checkbox before Confirm Match is enabled',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'session-confirm-test',
        peerFingerprint: '1111222233334444555566667777888811112222333344445555666677778888',
        peerDeviceName: 'Trusted PC',
        sasCode: '87654321',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap Confirm Match without checkbox -> should NOT confirm
      await tester.tap(find.text('Confirm Match'));
      await tester.pump();
      expect(fakeState.lastConfirmedSessionId, isNull);

      // Check SAS confirmation box
      await tester.tap(find.text('I compared the codes on both screens and they match.'));
      await tester.pumpAndSettle();

      // Tap Confirm Match after checking box -> should confirm
      await tester.tap(find.text('Confirm Match'));
      await tester.pump(const Duration(seconds: 3));

      expect(fakeState.lastConfirmedSessionId, equals('session-confirm-test'));
      expect(fakeState.lastConfirmedValue, isTrue);
    });

    testWidgets('User tapping Decline delivers confirmed=false',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'session-decline-test',
        peerFingerprint: '9999888877776666555544443333222211110000111122223333444455556666',
        peerDeviceName: 'Rogue Device',
        sasCode: '99990000',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap Decline
      await tester.tap(find.text('Decline'));
      await tester.pump();

      expect(fakeState.lastConfirmedSessionId, equals('session-decline-test'));
      expect(fakeState.lastConfirmedValue, isFalse);
      expect(fakeState.lastIsIdentityReplacementDecline, isFalse);
    });

    testWidgets('Identity changed warning card displayed and decline sets isIdentityReplacementDecline=true',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'session-identity-change-test',
        peerFingerprint: 'ffff111122223333444455556666777788889999aaaabbbbccccddddeeeeffff',
        peerDeviceName: 'Reinstalled Laptop',
        sasCode: '55667788',
        isIdentityChanged: true,
        oldFingerprint: '0000111122223333444455556666777788889999aaaabbbbccccddddeeeeffff',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify identity change security warning
      expect(find.text('Security Warning: Identity Changed'), findsOneWidget);
      expect(find.textContaining('The device "Reinstalled Laptop" has a different cryptographic identity'), findsOneWidget);
      expect(find.textContaining('Previous key: 0000111122223333...'), findsOneWidget);

      // Decline identity replacement
      await tester.ensureVisible(find.text('Decline'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Decline'));
      await tester.pump();

      expect(fakeState.lastConfirmedSessionId, equals('session-identity-change-test'));
      expect(fakeState.lastConfirmedValue, isFalse);
      expect(fakeState.lastIsIdentityReplacementDecline, isTrue);
    });

    testWidgets('Remote device cancel or disconnect dismisses sheet',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'session-cancel-test',
        peerFingerprint: '1234123412341234123412341234123412341234123412341234123412341234',
        peerDeviceName: 'Remote Device',
        sasCode: '11223344',
      );
      fakeState.setActivePairingForTest(event);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Simulate remote cancellation clearing active incoming pairing
      fakeState.setActivePairingForTest(null);
      await tester.pump();

      expect(find.text('Pairing Cancelled'), findsOneWidget);
      expect(find.text('The remote device cancelled or disconnected.'), findsOneWidget);
    });

    testWidgets('Dismissing/disposing pairing sheet without answering writes nothing (declines)',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingPairing,
        sessionId: 'session-dismiss-test',
        peerFingerprint: 'aaaabbbbccccddddeeeeffff0000111122223333444455556666777788889999',
        peerDeviceName: 'Ignored Peer',
        sasCode: '43218765',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PairingSheet(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Unmount the widget without tapping Confirm or Decline
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      await tester.pumpAndSettle();

      // Automatic safety decline on dispose
      expect(fakeState.lastConfirmedSessionId, equals('session-dismiss-test'));
      expect(fakeState.lastConfirmedValue, isFalse);
    });
  });
}
