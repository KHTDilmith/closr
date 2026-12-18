import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/splash_screen.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final List<MethodCall> platformCalls = [];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('beside_splash_error_test_');
    platformCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Splash Error Screen & Identity Reset Unit Tests', () {
    test('resetIdentityAndReinitialize deletes only identity files and preserves chats, history and settings', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      // Create dummy identity files
      final certFile = File('${tempDir.path}/device_cert.der')..writeAsStringSync('dummy_cert_bytes');
      final keyFile = File('${tempDir.path}/device_key.enc')..writeAsStringSync('dummy_key_bytes');
      final legacyKeyFile = File('${tempDir.path}/device_key.der')..writeAsStringSync('legacy_key_bytes');

      // Create user data files that must NOT be deleted
      final chatFile = File('${tempDir.path}/chat_messages.json')..writeAsStringSync('{"messages":[]}');
      final histFile = File('${tempDir.path}/history.json')..writeAsStringSync('[]');
      final settFile = File('${tempDir.path}/settings.json')..writeAsStringSync('{}');

      expect(certFile.existsSync(), isTrue);
      expect(keyFile.existsSync(), isTrue);
      expect(legacyKeyFile.existsSync(), isTrue);
      expect(chatFile.existsSync(), isTrue);
      expect(histFile.existsSync(), isTrue);
      expect(settFile.existsSync(), isTrue);

      await state.resetIdentityAndReinitialize();

      // Identity files must be removed
      expect(certFile.existsSync(), isFalse, reason: 'device_cert.der must be deleted');
      expect(keyFile.existsSync(), isFalse, reason: 'device_key.enc must be deleted');
      expect(legacyKeyFile.existsSync(), isFalse, reason: 'device_key.der must be deleted');

      // User data files must remain untouched
      expect(chatFile.existsSync(), isTrue, reason: 'chat_messages.json must NOT be deleted');
      expect(histFile.existsSync(), isTrue, reason: 'history.json must NOT be deleted');
      expect(settFile.existsSync(), isTrue, reason: 'settings.json must NOT be deleted');
    });

    testWidgets('SplashScreen displays error screen when initError is set', (tester) async {
      final state = BesideState();
      state.setInitErrorForTesting('DPAPI decrypt error: invalid credential context');

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            state: state,
            onLoaded: () {},
            minimumDuration: Duration.zero,
          ),
        ),
      );
      await tester.pump();

      // Verify Error Header & Short Plain Message
      expect(find.text("Closr couldn't start"), findsOneWidget);
      expect(
        find.textContaining("The cryptographic engine failed to initialize"),
        findsOneWidget,
      );
      expect(
        find.textContaining("DPAPI decrypt error: invalid credential context"),
        findsOneWidget,
      );

      // Verify Three Action Buttons
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Create new identity'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Copy error details'), findsOneWidget);
    });

    testWidgets('SplashScreen opens confirmation dialog before creating new identity', (tester) async {
      final state = BesideState();
      state.setInitErrorForTesting('Key load failure');

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            state: state,
            onLoaded: () {},
            minimumDuration: Duration.zero,
          ),
        ),
      );
      await tester.pump();

      // Tap "Create new identity"
      await tester.tap(find.widgetWithText(OutlinedButton, 'Create new identity'));
      await tester.pump(const Duration(milliseconds: 300));

      // Verify Warning Dialog
      expect(find.text('Create New Identity?'), findsOneWidget);
      expect(
        find.textContaining('All previously paired devices must be paired again'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Your chats, transfer history, and settings will NOT be deleted'),
        findsOneWidget,
      );

      // Dismiss dialog via Cancel
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Create New Identity?'), findsNothing);
    });

    testWidgets('SplashScreen triggers error view when startup takes longer than 15s timeout', (tester) async {
      final state = BesideState();

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            state: state,
            onLoaded: () {},
            minimumDuration: Duration.zero,
            startupTimeout: const Duration(milliseconds: 50),
          ),
        ),
      );
      await tester.pump();

      // Initially shows loading
      expect(find.byKey(const ValueKey('splash_loading_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('splash_error_view')), findsNothing);

      // Fast-forward past timeout
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 350));

      // Now transitions to error view
      expect(find.byKey(const ValueKey('splash_error_view')), findsOneWidget);
      expect(find.text("Closr couldn't start"), findsOneWidget);
      expect(
        find.textContaining("Starting Closr took longer than 15 seconds"),
        findsOneWidget,
      );
    });

    testWidgets('Copy error details writes to system clipboard', (tester) async {
      final state = BesideState();
      state.setInitErrorForTesting('Specific Rust bridge error');

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            state: state,
            onLoaded: () {},
            minimumDuration: Duration.zero,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.widgetWithText(TextButton, 'Copy error details'));
      await tester.pump();

      final copyCalls = platformCalls.where((c) => c.method == 'Clipboard.setData');
      expect(copyCalls.isNotEmpty, isTrue, reason: 'Expected Clipboard.setData to be called');
      final clipData = copyCalls.first.arguments as Map;
      expect(clipData['text'], contains('Specific Rust bridge error'));
    });
  });
}
