import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.beside.app/platform'),
      (call) async {
        if (call.method == 'getDeviceIdentity') {
          return {
            'deviceName': 'Bench PC',
            'deviceType': 'desktop',
          };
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

  testWidgets('Scenario S10: Stress test 100 open/close navigation sheet cycles', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = BesideState();
    state.setDeviceInfoForTesting(
      const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(state: state),
      ),
    );
    await tester.pumpAndSettle();

    final settingsBtn = find.byKey(const Key('appbar_settings_button'));
    expect(settingsBtn, findsOneWidget);

    for (int i = 1; i <= 100; i++) {
      await tester.tap(settingsBtn);
      await tester.pumpAndSettle();

      final sheet = find.byType(SettingsSheet);
      expect(sheet, findsOneWidget);

      final nav = Navigator.of(tester.element(sheet));
      nav.pop();
      await tester.pumpAndSettle();
    }

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(SettingsSheet), findsNothing);
  });
}
