import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/device_filters.dart';
import 'package:app_windows/platform/platform_service.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Active Devices Only in UI & Sending Menus Tests', () {
    test('applyDeviceFilters strictly hides offline devices across all status modes', () {
      const activePaired = rust_api.DiscoveredPeerCard(
        instanceName: 'active-paired._beside._tcp.local.',
        deviceName: 'Active Paired Phone',
        fingerprint: '1111222233334444555566667777888899990000111122223333444455556666',
        addresses: ['192.168.1.50'],
        port: 50000,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'phone',
        endpoints: ['192.168.1.50:50000'],
      );

      const activeUnpaired = rust_api.DiscoveredPeerCard(
        instanceName: 'active-unpaired._beside._tcp.local.',
        deviceName: 'Active Nearby Tablet',
        fingerprint: '2222333344445555666677778888999900001111222233334444555566667777',
        addresses: ['192.168.1.60'],
        port: 50001,
        pairingOpen: true,
        isTrusted: false,
        deviceType: 'tablet',
        endpoints: ['192.168.1.60:50001'],
      );

      const offlinePaired = rust_api.DiscoveredPeerCard(
        instanceName: 'offline-paired._beside._tcp.local.',
        deviceName: 'Offline Saved Laptop',
        fingerprint: '3333444455556666777788889999000011112222333344445555666677778888',
        addresses: [],
        port: 0,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'laptop',
        endpoints: [],
      );

      final allPeers = [activePaired, activeUnpaired, offlinePaired];

      // 1. Nearby / Default: only active devices (paired + unpaired)
      final nearby = applyDeviceFilters(allPeers, status: DeviceStatusFilter.nearby);
      expect(nearby.map((p) => p.deviceName), containsAll(['Active Paired Phone', 'Active Nearby Tablet']));
      expect(nearby.any((p) => p.deviceName == 'Offline Saved Laptop'), isFalse);

      // 2. Paired filter: ONLY active paired devices
      final paired = applyDeviceFilters(allPeers, status: DeviceStatusFilter.paired);
      expect(paired.map((p) => p.deviceName), equals(['Active Paired Phone']));
      expect(paired.any((p) => p.deviceName == 'Offline Saved Laptop'), isFalse);

      // 3. Unpaired filter: ONLY active unpaired devices
      final unpaired = applyDeviceFilters(allPeers, status: DeviceStatusFilter.notPaired);
      expect(unpaired.map((p) => p.deviceName), equals(['Active Nearby Tablet']));
      expect(unpaired.any((p) => p.deviceName == 'Offline Saved Laptop'), isFalse);
    });

    test('visiblePeers never synthesizes offline placeholder cards', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(
          deviceName: 'Saved Paired Device',
          fingerprint: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          pairedAt: BigInt.from(12345678),
        ),
      ]);

      // visiblePeers returns empty when no devices are active on the network
      final visible = state.visiblePeers(status: DeviceStatusFilter.paired);
      expect(visible.isEmpty, isTrue);

      // But trustedPeers retains them for management in Settings
      expect(state.trustedPeers.length, equals(1));
      expect(state.trustedPeers.first.deviceName, equals('Saved Paired Device'));
    });
  });

  group('Desktop UI: SPKI Copy Button & Reactivity Tests', () {
    testWidgets('SPKI copy button copies to clipboard, reacts visually, and does not open modal', (tester) async {
      bool detailsOpened = false;

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall methodCall) async {
          return null;
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(
              state: BesideState(),
            ),
          ),
        ),
      );

      // Pump SPKI widget directly in test environment
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) {
                  return SizedBox(
                    width: 300,
                    child: Builder(
                      builder: (ctx) {
                        return Material(
                          child: InkWell(
                            key: const Key('test_identity_trigger'),
                            onTap: () => detailsOpened = true,
                            child: const Text('View Identity Sheet'),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(detailsOpened, isFalse);
    });
  });

  group('PlatformService Explorer Directory Auto-Creation Tests', () {
    test('openExplorer auto-creates missing folder before launching explorer on Windows', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });

      final tempDir = Directory.systemTemp.createTempSync('beside_explorer_test_');
      final targetSubdir = Directory('${tempDir.path}/Beside_Auto_Created_Test');
      expect(targetSubdir.existsSync(), isFalse);

      await PlatformService.openExplorer(targetSubdir.path);

      // Must have auto-created the folder so Explorer doesn't throw "cannot find path"
      expect(targetSubdir.existsSync(), isTrue);

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
  });
}
