import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/screens/receive_dialog.dart';
import 'package:app_windows/screens/receive_message_dialog.dart';
import 'package:app_windows/screens/trusted_devices_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';

class FakeBesideState extends BesideState {
  String? lastTransferId;
  bool? lastTransferAccepted;
  List<TrustedPeer> mockTrusted = [];
  bool revokeAllCalled = false;

  @override
  List<TrustedPeer> get trustedPeers => mockTrusted;

  @override
  Future<void> revokeAllTrustedDevices() async {
    revokeAllCalled = true;
    mockTrusted = [];
    notifyListeners();
  }

  @override
  Future<void> confirmIncomingTransfer(String transferId, bool accept) async {
    lastTransferId = transferId;
    lastTransferAccepted = accept;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Receive Gating & Security Dialog Tests', () {
    testWidgets('Untrusted sender displays UNTRUSTED SENDER warning and requires explicit accept',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'transfer-untrusted-123',
        peerFingerprint: '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef',
        fileName: 'secret_file.pdf',
        fileSize: BigInt.from(2097152), // 2 MB
        isTrusted: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiveDialog(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify untrusted sender badge
      expect(find.text('UNTRUSTED SENDER (Explicit Accept Required)'), findsOneWidget);

      // Verify file details
      expect(find.text('secret_file.pdf'), findsOneWidget);
      expect(find.text('2.00 MB'), findsOneWidget);

      // Verify explicit buttons
      expect(find.text('Accept File'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
    });

    testWidgets('Verified paired device displays VERIFIED DEVICE badge',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'transfer-trusted-456',
        peerFingerprint: 'fedcba0987654321fedcba0987654321fedcba0987654321fedcba0987654321',
        fileName: 'photo.jpg',
        fileSize: BigInt.from(524288), // 512 KB
        isTrusted: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiveDialog(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify trusted badge
      expect(find.text('VERIFIED DEVICE (Paired)'), findsOneWidget);
      expect(find.text('photo.jpg'), findsOneWidget);
      expect(find.text('512.0 KB'), findsOneWidget);
    });

    testWidgets('Tapping Accept File delivers accept=true',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'transfer-accept-789',
        fileName: 'document.txt',
        fileSize: BigInt.from(1024),
        isTrusted: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiveDialog(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('Accept File'));
      await tester.pumpAndSettle();

      expect(fakeState.lastTransferId, equals('transfer-accept-789'));
      expect(fakeState.lastTransferAccepted, isTrue);
    });

    testWidgets('Tapping Decline delivers accept=false',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final event = ListenerEvent(
        eventType: ListenerEventType.incomingTransfer,
        transferId: 'transfer-decline-000',
        fileName: 'unwanted.exe',
        fileSize: BigInt.from(1048576),
        isTrusted: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiveDialog(
              state: fakeState,
              incomingEvent: event,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();

      expect(fakeState.lastTransferId, equals('transfer-decline-000'));
      expect(fakeState.lastTransferAccepted, isFalse);
    });

    testWidgets('ReceiveMessageDialog renders single Copy button and character count without duplicate green copy',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      final msg = ReceivedTextMessage(
        transferId: 'msg-test-123',
        senderName: 'Thisal Redmi Note 15',
        senderFingerprint: '85d780fcbbe1055db450a1b2c3d4e5f6',
        content: 'gghh',
        timestamp: DateTime.now(),
        isTrusted: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiveMessageDialog(
              state: fakeState,
              initialMessage: msg,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify header and sender
      expect(find.text('Direct Message'), findsOneWidget);
      expect(find.text('From Thisal Redmi Note 15'), findsOneWidget);
      expect(find.text('VERIFIED DEVICE (Paired)'), findsOneWidget);

      // Verify message content and character count
      expect(find.text('gghh'), findsOneWidget);
      expect(find.text('4 characters'), findsOneWidget);

      // Verify that there is exactly ONE 'Copy' button and NO 'Copy Again' button
      expect(find.text('Copy Again'), findsNothing);
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);

      // Tap Copy
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
    });

    testWidgets('TrustedDevicesSheet renders Delete All button when devices exist and revokes on confirmation',
        (WidgetTester tester) async {
      final fakeState = FakeBesideState();
      fakeState.mockTrusted = [
        TrustedPeer(
          deviceName: 'Redmi Note 15',
          fingerprint: '11223344556677889900aabbccddeeff',
          pairedAt: BigInt.from(1700000000),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrustedDevicesSheet(
              state: fakeState,
              isInline: true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify title and Delete All button exists
      expect(find.text('Trusted Devices (1)'), findsOneWidget);
      expect(find.text('Delete All'), findsOneWidget);

      // Tap Delete All
      await tester.tap(find.text('Delete All'));
      await tester.pumpAndSettle();

      // Confirmation dialog should be visible
      expect(find.text('Delete All Trusted Devices?'), findsOneWidget);

      // Tap confirmation 'Delete All'
      await tester.tap(find.widgetWithText(FilledButton, 'Delete All'));
      await tester.pumpAndSettle();

      expect(fakeState.revokeAllCalled, isTrue);
      expect(fakeState.trustedPeers.isEmpty, isTrue);
      expect(find.text('No trusted devices yet'), findsOneWidget);
    });
  });
}

