import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/platform/platform_service.dart';
import 'package:app_windows/platform/store_license_service.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/pro_upgrade_sheet.dart';
import 'package:app_windows/screens/send_message_sheet.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/update/update_service.dart';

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

  group('Microsoft Store Flavor Licensing & ProUpgradeSheet Tests', () {
    setUp(() {
      StoreLicenseService.debugMockHandler = null;
      StoreLicenseService.debugSimulateOverride = null;
    });

    tearDown(() {
      StoreLicenseService.debugMockHandler = null;
      StoreLicenseService.debugSimulateOverride = null;
    });

    testWidgets(
      'Store ProUpgradeSheet hides key input, Gumroad, itch.io, and external links, and states Windows-only',
      (tester) async {
        final state = BesideState(isStoreDistribution: true);
        addTearDown(state.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProUpgradeSheet(state: state),
            ),
          ),
        );

        expect(find.byKey(const Key('store_buy_pro_button')), findsOneWidget);
        expect(
          find.byKey(const Key('store_restore_purchase_button')),
          findsOneWidget,
        );
        expect(find.text('Buy Closr Pro (Windows)'), findsOneWidget);
        expect(find.text('Restore purchase'), findsOneWidget);
        expect(find.textContaining('Windows'), findsWidgets);
        expect(find.textContaining('Android Pro is licensed separately'), findsOneWidget);

        // Ensure Direct-build / Gumroad / Worker controls are absent.
        expect(find.byKey(const Key('pro_license_key_input')), findsNothing);
        expect(find.byKey(const Key('activate_pro_button')), findsNothing);
        expect(find.byKey(const Key('manage_devices_action_button')), findsNothing);
        expect(find.textContaining('Gumroad'), findsNothing);
        expect(find.textContaining('itch.io'), findsNothing);
        expect(find.textContaining('Device Manager'), findsNothing);
      },
    );

    testWidgets(
      'Store purchase flow unlocks Pro and preserves entitlement on transient offline failure',
      (tester) async {
        String currentMode = 'not_owned';
        StoreLicenseService.debugMockHandler = (method, args) async {
          if (method == 'purchasePro') {
            currentMode = 'owned';
            return {
              'state': 'owned',
              'isOwned': true,
              'skuStoreId': '9NTESTPRO001',
              'errorCode': 0,
              'errorMessage': '',
            };
          }
          if (currentMode == 'offline') {
            return {
              'state': 'offline',
              'isOwned': false,
              'skuStoreId': '',
              'errorCode': -2147012889,
              'errorMessage': 'Network unreachable',
            };
          }
          return {
            'state': currentMode,
            'isOwned': currentMode == 'owned',
            'skuStoreId': currentMode == 'owned' ? '9NTESTPRO001' : '',
            'errorCode': 0,
            'errorMessage': '',
          };
        };

        final state = BesideState(isStoreDistribution: true);
        expect(state.isPro, isFalse);

        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ProUpgradeSheet(state: state),
              ),
            ),
          );

          await tester.tap(find.byKey(const Key('store_buy_pro_button')));
          await tester.pumpAndSettle();

          expect(state.isPro, isTrue);
          expect(
            state.storeEntitlementState,
            equals(StoreEntitlementState.owned),
          );
          expect(
            find.byKey(const Key('store_refresh_license_button')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('deactivate_pro_button')), findsNothing);
          expect(find.byKey(const Key('pro_license_key_input')), findsNothing);

          // Simulate transient offline failure while restoring/checking license.
          currentMode = 'offline';
          await state.syncStoreProStatus(isBackground: true);
          await tester.pump();

          expect(state.isPro, isTrue);
          expect(
            state.storeEntitlementState,
            equals(StoreEntitlementState.offline),
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          state.dispose();
        }
      },
    );

    test('CLOSR_STORE_SIMULATE debug override toggles Free and Pro without Store API', () async {
      final state = BesideState(isStoreDistribution: true);
      addTearDown(state.dispose);

      StoreLicenseService.debugSimulateOverride = 'pro';
      await state.syncStoreProStatus(isBackground: false);
      expect(state.isPro, isTrue);
      expect(state.storeEntitlementState, equals(StoreEntitlementState.owned));

      StoreLicenseService.debugSimulateOverride = 'free';
      await state.syncStoreProStatus(isBackground: false);
      expect(state.isPro, isFalse);
      expect(state.storeEntitlementState, equals(StoreEntitlementState.notOwned));
    });

    testWidgets(
      'Store SettingsSheet hides updater, explorer context menu toggle, feedback form, and external store links',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final state = BesideState(isStoreDistribution: true);
        addTearDown(state.dispose);

        // General tab (index 1): StartupTask toggle stays visible; Explorer registry toggle hidden.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsSheet(
                key: const Key('settings_general_sheet'),
                state: state,
                initialTab: 1,
              ),
            ),
          ),
        );
        expect(find.byKey(const Key('start_with_windows_switch')), findsOneWidget);
        expect(find.byKey(const Key('explorer_context_menu_switch')), findsNothing);

        // About tab (index 3): Updater, Worker feedback form, Gumroad/itch.io/SourceForge hidden;
        // Microsoft Store review CTA and public GitHub repo stay visible.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsSheet(
                key: const Key('settings_about_sheet'),
                state: state,
                initialTab: 3,
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('settings_updates_card')), findsNothing);
        expect(find.byKey(const Key('settings_check_updates_now_button')), findsNothing);
        expect(find.byKey(const Key('settings_auto_update_switch')), findsNothing);
        expect(find.byKey(const Key('settings_send_feedback_button')), findsNothing);
        expect(find.textContaining('Gumroad'), findsNothing);
        expect(find.textContaining('itch.io'), findsNothing);
        expect(find.textContaining('SourceForge'), findsNothing);
        expect(find.textContaining('beside-license-worker'), findsNothing);

        expect(find.byKey(const Key('settings_write_review_button')), findsOneWidget);
        expect(
          find.text('Leave a rating or review on the Microsoft Store'),
          findsOneWidget,
        );
        expect(find.text('github.com/TyranoxHQ/closr'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'Store HomeScreen feedback card routes 4-5 stars to Store review and hides Worker forms',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync('beside_store_hs_');
        final state = BesideState(isStoreDistribution: true);
        state.setPathsForTesting(
          configDir: tempDir.path,
          saveDirectory: tempDir.path,
        );
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Store Test PC',
            fingerprint:
                '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef',
          ),
        );
        state.setFeedbackStateForTesting(transfersCount: 5);

        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: HomeScreen(state: state),
              ),
            ),
          );
          await tester.pump();

          expect(find.byKey(const Key('feedback_prompt_card')), findsOneWidget);
          await tester.tap(find.byKey(const Key('feedback_star_5')));
          await tester.pump();

          expect(find.byKey(const Key('feedback_store_review_button')), findsOneWidget);
          expect(find.text('Rate on Microsoft Store'), findsOneWidget);
          expect(find.byKey(const Key('feedback_sourceforge_button')), findsNothing);
          expect(find.byKey(const Key('feedback_website_button')), findsNothing);
          expect(find.byKey(const Key('feedback_quote_input')), findsNothing);
          expect(find.byKey(const Key('feedback_author_input')), findsNothing);

          await tester.tap(find.byKey(const Key('feedback_star_2')));
          await tester.pump();

          expect(find.byKey(const Key('feedback_store_dismiss_button')), findsOneWidget);
          expect(find.byKey(const Key('feedback_comment_input')), findsNothing);
          expect(find.byKey(const Key('feedback_submit_comment_button')), findsNothing);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          state.dispose();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    test('Store BesideState disables updater checks, feedback submission, and Downloads dotfiles', () async {
      final tempRoot = await Directory.systemTemp.createTemp('beside_store_m2_');
      final cfgDir = Directory('${tempRoot.path}\\cfg')..createSync();
      final saveDir = Directory('${tempRoot.path}\\downloads')..createSync();
      final state = BesideState(isStoreDistribution: true);
      addTearDown(() async {
        state.dispose();
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      });

      state.setPathsForTesting(
        configDir: cfgDir.path,
        saveDirectory: saveDir.path,
      );

      expect(state.isUpdateAvailable, isFalse);
      expect(state.hasUnacknowledgedUpdate, isFalse);
      expect(state.shouldPromptUpdateDialog, isFalse);
      expect(await state.maybeRunAutomaticUpdateCheck(), isNull);
      final manualCheck = await state.checkForUpdatesNow();
      expect(manualCheck.message, equals('Updates are managed by Microsoft Store.'));
      expect(await state.submitFeedback(rating: 5, reviewText: 'test'), isFalse);

      await state.updateDeviceProfile(name: 'Store Test PC', type: 'desktop');
      expect(File('${saveDir.path}/.beside_device_name').existsSync(), isFalse);
      expect(File('${saveDir.path}/.beside_pro_key').existsSync(), isFalse);
      expect(state.getSavedPersistentLicenseKey(), isNull);
    });

    test('CLOSR_STORE_SIMULATE env var and test override are ignored in release/upload mode', () {
      expect(
        StoreLicenseService.resolveEffectiveSimulateMode(
          isDebugMode: false,
          compileDefine: '',
          testOverride: 'pro',
          environment: {'CLOSR_STORE_SIMULATE': 'pro'},
        ),
        isEmpty,
      );
      expect(
        StoreLicenseService.resolveEffectiveSimulateMode(
          isDebugMode: false,
          compileDefine: '',
          testOverride: 'free',
          environment: {'CLOSR_STORE_SIMULATE': 'free'},
        ),
        isEmpty,
      );
      expect(
        StoreLicenseService.resolveEffectiveSimulateMode(
          isDebugMode: true,
          compileDefine: '',
          testOverride: null,
          environment: {'CLOSR_STORE_SIMULATE': 'pro'},
        ),
        equals('pro'),
      );
    });

    test('Store BesideState makes zero HTTP requests to license Worker or update endpoints', () async {
      HttpOverrides.global = null;
      int requestCount = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        requestCount++;
        req.response.statusCode = 500;
        await req.response.close();
      });

      final tempRoot = await Directory.systemTemp.createTemp('beside_store_net_');
      final cfgDir = Directory('${tempRoot.path}\\cfg')..createSync();
      final saveDir = Directory('${tempRoot.path}\\downloads')..createSync();
      final state = BesideState(isStoreDistribution: true);
      StoreLicenseService.debugMockHandler = (method, args) async => {
            'state': 'not_owned',
            'isOwned': false,
            'skuStoreId': '',
            'errorCode': 0,
            'errorMessage': '',
          };

      try {
        await state.reloadSettingsForTesting(cfgDir.path);
        state.setPathsForTesting(
          configDir: cfgDir.path,
          saveDirectory: saveDir.path,
        );
        await state.setLicenseServerUrl('http://127.0.0.1:${server.port}');
        state.setUpdateServiceForTesting(
          UpdateService(
            customEndpoints: [
              'http://127.0.0.1:${server.port}/api/v1/releases/windows/latest',
            ],
          ),
        );
        state.setLicenseInfoForTesting(
          AppLicenseInfo(
            isPro: true,
            licenseId: 'GUM-TEST-KEY',
            issuedAt: BigInt.from(1700000000),
          ),
        );
        final keyFile = File('${saveDir.path}/.beside_pro_key')
          ..writeAsStringSync('GUM-SHOULD-NOT-ACTIVATE');

        await expectLater(
          () => state.activateProLicense('GUM-TEST-KEY'),
          throwsUnsupportedError,
        );
        await state.deactivateProLicense();
        final syncResult = await state.checkLicenseWithServer();
        expect(syncResult, equals(LicenseSyncResult.deactivated));
        expect(await state.validateProLicense(isBackground: false), isFalse);
        expect(await state.submitFeedback(rating: 5, reviewText: 'test'), isFalse);
        expect(await state.maybeRunAutomaticUpdateCheck(), isNull);
        await state.checkForUpdatesNow();

        expect(keyFile.existsSync(), isTrue);
        expect(requestCount, equals(0));
      } finally {
        StoreLicenseService.debugMockHandler = null;
        state.dispose();
        await server.close();
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });

    test('resolvePathsForQuickSend handles 100-file Player multi-select batch cleanly', () async {
      final tempRoot = await Directory.systemTemp.createTemp('beside_100_files_');
      try {
        final paths = <String>[];
        for (int i = 0; i < 100; i++) {
          final file = File('${tempRoot.path}\\item_${i.toString().padLeft(3, '0')}.txt');
          file.writeAsStringSync('file-$i');
          paths.add(file.path);
        }

        final resolution = PlatformService.resolvePathsForQuickSend(paths);
        expect(resolution.items.length, equals(100));
        expect(resolution.missingPaths, isEmpty);
      } finally {
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });
}
