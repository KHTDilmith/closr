import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/screens/pairing_sheet.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/theme/beside_theme.dart';

class _FakePairingSuccessState extends BesideState {
  @override
  Future<void> confirmIncomingPairing(
    String sessionId,
    bool confirmed, {
    bool isIdentityReplacementDecline = false,
  }) async {}

  @override
  Future<void> refreshTrustedPeers() async {}
}

void main() {
  testWidgets(
      'safePopRoute never pops the root route even when called directly or repeatedly during modal exit animation',
      (WidgetTester tester) async {
    late BuildContext rootContext;
    BuildContext? modalContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rootContext = context;
            return Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      builder: (ctx) {
                        modalContext = ctx;
                        return const SizedBox(
                          height: 200,
                          child: Center(child: Text('Test Modal')),
                        );
                      },
                    );
                  },
                  child: const Text('Open Modal'),
                ),
              ),
            );
          },
        ),
      ),
    );

    // 1. Calling safePopRoute on the root route must be a no-op and return false.
    expect(safePopRoute(rootContext), isFalse);
    expect(find.text('Open Modal'), findsOneWidget);

    // 2. Open modal bottom sheet.
    await tester.tap(find.text('Open Modal'));
    await tester.pumpAndSettle();
    expect(find.text('Test Modal'), findsOneWidget);
    expect(modalContext, isNotNull);

    // 3. Pop the modal once, then immediately call safePopRoute again during
    // the 200ms exit transition while modalContext!.mounted is still true.
    expect(safePopRoute(modalContext!), isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    expect(modalContext!.mounted, isTrue);

    // Without the ModalRoute.isCurrent / canPop guard, a second pop during the
    // exit animation would pop the root route and trigger
    // Failed assertion: '_history.isNotEmpty': is not true.
    expect(safePopRoute(modalContext!), isFalse);
    expect(safePopRoute(rootContext), isFalse);

    await tester.pumpAndSettle();
    expect(find.text('Open Modal'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'PairingSheet manual Close + autoCloseTimer does not double-pop root route',
      (WidgetTester tester) async {
    final state = _FakePairingSuccessState();
    const incomingEvent = ListenerEvent(
      eventType: ListenerEventType.incomingPairing,
      sessionId: 'sess-123',
      sasCode: '12345678',
      peerDeviceName: 'Test Phone',
      peerFingerprint:
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () =>
                    PairingSheet.showIncoming(context, state, incomingEvent),
                child: const Text('Start Pairing'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start Pairing'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('I compared the codes on both screens and they match.'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm Match'), findsOneWidget);
    await tester.tap(find.text('Confirm Match'));
    await tester.pump();

    // Pairing succeeded and 'Close' button is visible while the 2-second
    // _autoCloseTimer is active.
    expect(find.text('Close'), findsOneWidget);

    // Advance to 1900ms (just before the 2-second auto-close timer fires),
    // tap 'Close' to start the 250ms modal exit animation, and then advance
    // past 2000ms while the sheet is mid-exit.
    await tester.pump(const Duration(milliseconds: 1900));
    await tester.tap(find.text('Close'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    // Root route must still be intact with no Navigator assertion failure.
    expect(find.text('Start Pairing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
