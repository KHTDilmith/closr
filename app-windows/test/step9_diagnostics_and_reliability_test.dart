import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/history_item.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Step 9: Platform Diagnostics & Long-Run Reliability Guards (Windows)', () {
    test('buildSanitizedDiagnosticsReport outputs operational metrics without leaking secrets, IPs, filenames, or content', () {
      final state = BesideState();
      const fullOwnFp = 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Secret Alice Laptop',
          fingerprint: fullOwnFp,
        ),
      );
      state.setLicenseInfoForTesting(
        const AppLicenseInfo(
          isPro: true,
          licenseId: 'PRO-SECRET-KEY-9999',
        ),
      );

      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
        deviceName: 'Private Office PC',
        addresses: ['192.168.42.99'],
        port: 61734,
        endpoints: ['192.168.42.99:61734'],
        deviceType: 'desktop',
        lastSeen: DateTime.now(),
      ));

      state.addHistoryItemForTesting(BesideHistoryItem(
        id: 'tx_secret',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Private Office PC',
        peerFingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
        title: 'confidential_payroll_2026.xlsx',
        filePath: r'C:\Users\Alice\SecretDocs\confidential_payroll_2026.xlsx',
        content: 'SuperSecretPassword123',
        totalBytes: 4096,
        isSuccess: true,
        timestamp: DateTime.now(),
      ));

      state.cacheReceivedTextForTesting('rx_secret', 'PrivateClipboardTokenXYZ');

      final report = state.buildSanitizedDiagnosticsReport(
        now: DateTime.utc(2026, 11, 4, 12, 0, 0),
      );

      // Expected operational headers and metrics
      expect(report, contains('=== Closr Sanitized Diagnostics ==='));
      expect(report, contains('Generated (UTC): 2026-11-04T12:00:00.000Z'));
      expect(report, contains('Tier: PRO'));
      expect(report, contains('Identity Prefix: abcdef01'));
      expect(report, contains('Cached Peer Endpoints: 1/100'));
      expect(report, contains('History Entries: 1/500'));
      expect(report, contains('Cached Received Texts: 1/50'));

      // Strict redaction checks: zero sensitive data leaked
      expect(report, isNot(contains(fullOwnFp)));
      expect(report, isNot(contains('Secret Alice Laptop')));
      expect(report, isNot(contains('PRO-SECRET-KEY-9999')));
      expect(report, isNot(contains('192.168.42.99')));
      expect(report, isNot(contains('Private Office PC')));
      expect(report, isNot(contains('confidential_payroll_2026.xlsx')));
      expect(report, isNot(contains('SecretDocs')));
      expect(report, isNot(contains('SuperSecretPassword123')));
      expect(report, isNot(contains('PrivateClipboardTokenXYZ')));
    });

    test('resetNetworkStackAndCaches clears cooldowns, prunes stale endpoints, and triggers rebind executor', () async {
      final state = BesideState();
      var rebindCalled = false;
      state.setRebindExecutorForTesting(() async {
        rebindCalled = true;
      });

      const peerFp = 'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';
      state.recordPeerDeclined(peerFp);
      state.recordPeerDeclined(peerFp);
      expect(state.isPeerInCooldown(peerFp), isTrue);

      const staleEndpointFp = 'aaaa0000aaaa0000aaaa0000aaaa0000aaaa0000aaaa0000aaaa0000aaaa0000';
      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: staleEndpointFp,
        deviceName: 'Old Device',
        addresses: ['10.0.0.55'],
        port: 61734,
        endpoints: ['10.0.0.55:61734'],
        deviceType: 'phone',
        lastSeen: DateTime.now().subtract(const Duration(days: 60)),
      ));
      expect(state.peerEndpointCacheForTesting.containsKey(staleEndpointFp), isTrue);

      await state.resetNetworkStackAndCaches();

      expect(state.isPeerInCooldown(peerFp), isFalse);
      expect(state.peerEndpointCacheForTesting.containsKey(staleEndpointFp), isFalse);
      expect(rebindCalled, isTrue);
    });

    testWidgets('SettingsSheet About tab displays Diagnostics & Reliability actions and triggers copy and reset', (tester) async {
      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall methodCall) async {
          if (methodCall.method == 'Clipboard.setData') {
            final args = methodCall.arguments as Map<dynamic, dynamic>;
            copiedClipboardText = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final state = BesideState();
      var resetTriggered = false;
      state.setRebindExecutorForTesting(() async {
        resetTriggered = true;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(state: state, initialTab: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final copyBtn = find.byKey(const Key('settings_copy_diagnostics_button'));
      await tester.ensureVisible(copyBtn);
      await tester.pumpAndSettle();
      await tester.tap(copyBtn);
      await tester.pumpAndSettle();

      expect(copiedClipboardText, isNotNull);
      expect(copiedClipboardText, contains('=== Closr Sanitized Diagnostics ==='));
      expect(find.text('Sanitized diagnostics copied to clipboard'), findsOneWidget);

      final resetBtn = find.byKey(const Key('settings_reset_network_button'));
      await tester.ensureVisible(resetBtn);
      await tester.pumpAndSettle();
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();

      expect(resetTriggered, isTrue);
    });
  });
}
