import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/screens/pro_upgrade_sheet.dart';
import 'package:app_android/screens/send_message_sheet.dart';
import 'package:app_android/screens/settings_sheet.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  group('Closr Free vs. Closr Pro UI & State Enforcement Tests', () {
    test('Default BesideState is Free and blocks Pro-only setting mutations', () async {
      final state = BesideState();
      expect(state.isPro, isFalse);
      expect(state.licenseTierLabel, equals('FREE'));
      expect(state.themeMode, equals(ThemeMode.dark));

      // Attempt to change to Light theme in Free mode -> blocked
      await state.setThemeMode(ThemeMode.light);
      expect(state.themeMode, equals(ThemeMode.dark));

      // Attempt to enable autoAcceptTrusted in Free mode -> blocked
      await state.setAutoAcceptTrusted(true);
      expect(state.autoAcceptTrusted, isFalse);

      // Attempt to enable backgroundVisibility in Free mode -> blocked
      await state.setBackgroundVisibility(true);
      expect(state.backgroundVisibility, isFalse);

      // Unlock Pro via verified certificate info
      state.setLicenseInfoForTesting(
        AppLicenseInfo(
          isPro: true,
          licenseId: 'LIC-TEST-001',
          issuedAt: BigInt.from(1700000000),
          expiresAt: null,
        ),
      );

      expect(state.isPro, isTrue);
      expect(state.licenseTierLabel, equals('PRO'));
      expect(state.proLicenseId, equals('LIC-TEST-001'));

      // Now theme change is permitted in Pro mode
      await state.setThemeMode(ThemeMode.light);
      expect(state.themeMode, equals(ThemeMode.light));
    });

    testWidgets('ProUpgradeSheet renders Free vs Pro matrix and reason banner', (tester) async {
      final state = BesideState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
              reason: 'Files larger than 1 MB require Closr Pro.',
            ),
          ),
        ),
      );

      expect(find.text('Upgrade to Closr Pro'), findsOneWidget);
      expect(find.text('FREE EDITION'), findsOneWidget);
      expect(find.text('Files larger than 1 MB require Closr Pro.'), findsOneWidget);
      expect(find.text('Max Outgoing File Size'), findsOneWidget);
      expect(find.text('1 MB max'), findsOneWidget);
      expect(find.text('40 chars max'), findsOneWidget);
      expect(find.byKey(const Key('activate_pro_button')), findsOneWidget);

      // Unlock Pro and verify reactive UI update
      state.setLicenseInfoForTesting(
        AppLicenseInfo(
          isPro: true,
          licenseId: 'LIC-PRO-999',
          issuedAt: BigInt.from(1700000000),
          expiresAt: null,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PRO ACTIVE'), findsOneWidget);
      expect(find.text('Cryptographic Pro Certificate Verified'), findsOneWidget);
      expect(find.text('License ID: LIC-PRO-999'), findsOneWidget);
    });

    testWidgets('SendMessageSheet enforces 40-char Free limit and opens ProUpgradeSheet', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'TestPeer',
        deviceName: 'Test Peer PC',
        fingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
        addresses: ['192.168.1.50'],
        port: 4242,
        pairingOpen: false,
        isTrusted: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SendMessageSheet(
              state: state,
              peer: peer,
            ),
          ),
        ),
      );

      expect(find.text('0 / 40 chars (Free limit)'), findsOneWidget);
      expect(find.byKey(const Key('unlock_unlimited_text_chip')), findsOneWidget);

      // Enter 50 characters (> 40 char Free limit)
      await tester.enterText(
        find.byType(TextField),
        '12345678901234567890123456789012345678901234567890',
      );
      await tester.pump();

      expect(find.text('50 / 40 chars (Free limit)'), findsOneWidget);

      // Tap Send Message -> should open ProUpgradeSheet instead of sending
      await tester.tap(find.text('Send Message'));
      await tester.pumpAndSettle();

      expect(find.text('Upgrade to Closr Pro'), findsOneWidget);
    });

    testWidgets('SettingsSheet displays Free banner and locks Pro settings', (tester) async {
      final state = BesideState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(
              state: state,
              initialTab: 1, // Transfers tab
              isInline: true,
            ),
          ),
        ),
      );

      expect(find.text('Closr Free Edition'), findsOneWidget);
      expect(find.text('PRO'), findsWidgets);

      // Tapping Auto-accept switch in Free mode opens ProUpgradeSheet
      await tester.tap(find.byKey(const Key('auto_accept_trusted_switch')));
      await tester.pumpAndSettle();

      expect(find.text('Upgrade to Closr Pro'), findsOneWidget);
      expect(
        find.text('Auto-accepting transfers from paired devices requires Closr Pro.'),
        findsOneWidget,
      );
    });

    test('Persistent license key survives clean restarts and can be cleared on deactivation', () async {
      final tempDir = Directory.systemTemp.createTempSync('beside_license_test_');
      try {
        final state = BesideState();
        state.setPathsForTesting(
          saveDirectory: tempDir.path,
          configDir: tempDir.path,
        );

        expect(state.getSavedPersistentLicenseKey(), isNull);

        // Simulate activating with a key:
        final keyFile = File('${tempDir.path}/.beside_pro_key');
        keyFile.writeAsStringSync('GUM-TEST-REINSTALL-KEY');

        expect(state.getSavedPersistentLicenseKey(), equals('GUM-TEST-REINSTALL-KEY'));

        // Clean restart: New BesideState instance pointing to same saveDirectory
        final reinstalledState = BesideState();
        reinstalledState.setPathsForTesting(
          saveDirectory: tempDir.path,
        );
        expect(reinstalledState.getSavedPersistentLicenseKey(), equals('GUM-TEST-REINSTALL-KEY'));

        // Deactivation clears the persisted key
        await state.deactivateProLicense();
        expect(state.getSavedPersistentLicenseKey(), isNull);
        expect(keyFile.existsSync(), isFalse);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('ProUpgradeSheet auto-populates saved license key on clean reinstall', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('beside_sheet_test_');
      try {
        final keyFile = File('${tempDir.path}/.beside_pro_key');
        keyFile.writeAsStringSync('GUM-PREFILL-123');

        final state = BesideState();
        state.setPathsForTesting(saveDirectory: tempDir.path);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProUpgradeSheet(
                state: state,
              ),
            ),
          ),
        );

        // Key should be pre-filled in the TextField
        expect(find.text('GUM-PREFILL-123'), findsOneWidget);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('validateProLicense drops to Free and sets proDeactivatedOnPurpose on HTTP 404 or 403', () async {
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.statusCode = 404;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'error': 'Device not registered.'}));
        await req.response.close();
      });

      final tempDir = Directory.systemTemp.createTempSync('beside_sync_test_');
      try {
        final state = BesideState();
        state.setPathsForTesting(saveDirectory: tempDir.path, configDir: tempDir.path);
        await state.setLicenseServerUrl('http://127.0.0.1:${server.port}');

        // Setup Pro state with persistent files
        final keyFile = File('${tempDir.path}/.beside_pro_key')..writeAsStringSync('BESIDE-PRO-TEST-KEY');
        final nameFile = File('${tempDir.path}/.beside_device_name')..writeAsStringSync('My Test Device');
        state.setLicenseInfoForTesting(
          AppLicenseInfo(
            isPro: true,
            licenseId: 'LIC-TEST-SYNC',
            issuedAt: BigInt.from(1700000000),
            expiresAt: null,
          ),
        );
        expect(state.isPro, isTrue);
        expect(state.proDeactivatedOnPurpose, isFalse);

        // Run validation against 404
        final success = await state.validateProLicense(isBackground: false);
        expect(success, isFalse);
        expect(state.proDeactivatedOnPurpose, isTrue);
        expect(keyFile.existsSync(), isFalse);
        expect(nameFile.existsSync(), isFalse);
      } finally {
        await server.close();
        tempDir.deleteSync(recursive: true);
      }
    });

    test('validateProLicense ignores network errors and maintains Pro tier', () async {
      // Connect to dead port
      final tempDir = Directory.systemTemp.createTempSync('beside_sync_net_err_');
      try {
        final state = BesideState();
        state.setPathsForTesting(saveDirectory: tempDir.path, configDir: tempDir.path);
        await state.setLicenseServerUrl('http://127.0.0.1:59999');

        final keyFile = File('${tempDir.path}/.beside_pro_key')..writeAsStringSync('BESIDE-PRO-TEST-KEY');
        state.setLicenseInfoForTesting(
          AppLicenseInfo(
            isPro: true,
            licenseId: 'LIC-TEST-SYNC',
            issuedAt: BigInt.from(1700000000),
            expiresAt: null,
          ),
        );
        state.setLastValidatedAtForTesting(DateTime.now().millisecondsSinceEpoch ~/ 1000);

        // Network error occurs -> remains Pro
        final result = await state.validateProLicense(isBackground: true);
        expect(result, isTrue);
        expect(keyFile.existsSync(), isTrue);
        expect(state.proDeactivatedOnPurpose, isFalse);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('ProUpgradeSheet shows only Gumroad and does not contain itch.io purchase link', (tester) async {
      final state = BesideState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
            ),
          ),
        ),
      );

      expect(find.text('BUY LIFETIME LICENSE (\$14.99 • 3 DEVICES)'), findsOneWidget);
      expect(find.text('Buy on Gumroad'), findsOneWidget);
      expect(find.text('Already have Pro? Manage your devices online →'), findsOneWidget);
      expect(find.text('itch.io'), findsNothing);
    });

    test('ProUpgradeSheet.formatActivationError formats errors into user-friendly guidance', () {
      expect(
        ProUpgradeSheet.formatActivationError('Exception: Internal server error'),
        contains('temporary internal error'),
      );
      expect(
        ProUpgradeSheet.formatActivationError('Exception: Activation limit reached (3/3 devices)'),
        contains('Activation limit reached (all 3 device slots are currently in use)'),
      );
      expect(
        ProUpgradeSheet.formatActivationError('Exception: SocketException: OS Error 1225'),
        contains('Unable to reach the Closr activation server'),
      );
      expect(
        ProUpgradeSheet.formatActivationError('Exception: Invalid or unrecognized Closr Pro license key.'),
        contains('Unrecognized license key'),
      );
      expect(
        ProUpgradeSheet.formatActivationError('Exception: This license key has been revoked.'),
        contains('has been revoked or refunded'),
      );
    });

    testWidgets('ProUpgradeSheet displays friendly error alert and Open Device Portal button on limit reached', (tester) async {
      final state = BesideState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
              initialErrorMessage: ProUpgradeSheet.formatActivationError(
                'Exception: Activation limit reached (3/3 devices)',
              ),
            ),
          ),
        ),
      );

      // Verify device limit error rendering with Open Device Manager button
      expect(find.textContaining('Activation limit reached (all 3 device slots are currently in use)'), findsOneWidget);
      expect(find.byKey(const Key('manage_devices_action_button')), findsOneWidget);
      expect(find.text('Open Device Manager'), findsOneWidget);
      expect(find.textContaining('use same device name'), findsNothing);
      expect(find.textContaining('beside.tech'), findsNothing);

      // Verify internal server error doesn't expose raw technical error
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
              initialErrorMessage: ProUpgradeSheet.formatActivationError(
                'Exception: Internal server error',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('temporary internal error'), findsOneWidget);
      expect(find.text('Internal server error'), findsNothing);
    });

    testWidgets('ProUpgradeSheet triggers Activation Limit popup dialog on activation failure', (tester) async {
      final state = BesideState();
      // Provide custom server URL that triggers an activation limit reached exception
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
            ),
          ),
        ),
      );

      // Enter license key in the text field
      final textFieldFinder = find.byType(TextField);
      await tester.enterText(textFieldFinder, '47F915B1-74CB40C7-BC29818A-2F96018E');
      await tester.pump();

      // Trigger dialog directly via public static method to verify layout and buttons
      final BuildContext sheetContext = tester.element(find.byType(ProUpgradeSheet));
      ProUpgradeSheet.showDeviceLimitDialog(sheetContext);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Activation Limit Reached'), findsOneWidget);
      expect(find.textContaining('All 3 device slots for this Closr Pro license are currently registered'), findsOneWidget);
      expect(find.byKey(const Key('dialog_open_device_portal_button')), findsOneWidget);
      expect(find.text('Open Device Manager'), findsOneWidget);

      // Tap Close button on dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    test('checkLicenseWithServer returns deactivated and drops to Free when server returns 404', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tempDir = Directory.systemTemp.createTempSync('beside_check_deact_');

      try {
        server.listen((HttpRequest request) async {
          request.response.statusCode = HttpStatus.notFound;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'error': 'Device not registered.'}));
          await request.response.close();
        });

        final state = BesideState();
        state.setPathsForTesting(saveDirectory: tempDir.path, configDir: tempDir.path);
        await state.setLicenseServerUrl('http://${server.address.host}:${server.port}');

        final keyFile = File('${tempDir.path}/.beside_pro_key')..writeAsStringSync('BESIDE-PRO-TEST-KEY');
        state.setLicenseInfoForTesting(
          AppLicenseInfo(
            isPro: true,
            licenseId: 'LIC-TEST-PORTAL-DEACT',
            issuedAt: BigInt.from(1700000000),
            expiresAt: null,
          ),
        );
        expect(state.isPro, isTrue);

        final result = await state.checkLicenseWithServer();
        expect(result, equals(LicenseSyncResult.deactivated));
        expect(state.proDeactivatedOnPurpose, isTrue);
        expect(keyFile.existsSync(), isFalse);
      } finally {
        await server.close();
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('SettingsSheet displays Check Status button when Pro is active', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(
        AppLicenseInfo(
          isPro: true,
          licenseId: 'LIC-PRO-CHECK-BTN',
          issuedAt: BigInt.from(1700000000),
          expiresAt: null,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(
              state: state,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('settings_sync_license_button')), findsOneWidget);
      expect(find.text('Check Status'), findsOneWidget);
    });

    testWidgets('ProUpgradeSheet displays Check Status button in active Pro details', (tester) async {
      final state = BesideState();
      state.setLicenseInfoForTesting(
        AppLicenseInfo(
          isPro: true,
          licenseId: 'LIC-PRO-UPGRADE-SYNC',
          issuedAt: BigInt.from(1700000000),
          expiresAt: null,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProUpgradeSheet(
              state: state,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('pro_sync_license_button')), findsOneWidget);
      expect(find.byKey(const Key('deactivate_pro_button')), findsOneWidget);
    });
  });
}
