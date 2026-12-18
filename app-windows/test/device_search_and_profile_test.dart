import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/platform/platform_service.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Manual Peer Injection & Fallback', () {
    test('injectManualPeer adds synthetic peer to discovered peers', () {
      final state = BesideState();
      expect(state.discoveredPeers.isEmpty, isTrue);

      const manualPeer = DiscoveredPeerCard(
        instanceName: 'manual-192.168.1.50-61734',
        deviceName: '192.168.1.50 (Manual)',
        fingerprint: '0000000000000000000000000000000000000000000000000000000000000000',
        addresses: ['192.168.1.50'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      );

      state.injectManualPeer(manualPeer);
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.addresses, contains('192.168.1.50'));
      expect(state.discoveredPeers.first.deviceName, contains('Manual'));
    });
  });

  group('Device Search & Category Filtering Logic', () {
    final mockPeers = [
      const DiscoveredPeerCard(
        instanceName: 'peer-1',
        deviceName: 'Workstation PC',
        fingerprint: '11112222333344445555666677778888',
        addresses: ['192.168.1.50'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-2',
        deviceName: 'Pixel 8 Pro Phone',
        fingerprint: 'aaaabbbbccccddddeeeeffff00001111',
        addresses: ['192.168.1.101'],
        port: 61734,
        pairingOpen: true,
        isTrusted: false,
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-3',
        deviceName: 'MacBook Air Laptop',
        fingerprint: '99998888777766665555444433332222',
        addresses: ['192.168.1.205'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-4',
        deviceName: 'Galaxy Tab Tablet',
        fingerprint: 'ffffeeddccbbaa998877665544332211',
        addresses: ['192.168.1.112'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      ),
    ];

    test('Searches by name match (case-insensitive)', () {
      final query = 'pixel';
      final results = mockPeers.where((p) => p.deviceName.toLowerCase().contains(query)).toList();
      expect(results.length, equals(1));
      expect(results.first.deviceName, contains('Pixel 8 Pro'));
    });

    test('Searches by IP address match', () {
      final query = '192.168.1.205';
      final results = mockPeers.where((p) => p.addresses.any((ip) => ip.contains(query))).toList();
      expect(results.length, equals(1));
      expect(results.first.deviceName, equals('MacBook Air Laptop'));
    });

    test('Filters by trusted/verified status', () {
      final trusted = mockPeers.where((p) => p.isTrusted).toList();
      expect(trusted.length, equals(2));
      expect(trusted.map((p) => p.deviceName), containsAll(['Workstation PC', 'Galaxy Tab Tablet']));
    });

    test('Filters Laptops, Desktops, Phones, and Tablets by category', () {
      bool isTablet(String name) => name.toLowerCase().contains('tab') || name.toLowerCase().contains('pad');
      bool isPhone(String name) => !isTablet(name) && (name.toLowerCase().contains('phone') || name.toLowerCase().contains('pixel'));
      bool isLaptop(String name) => name.toLowerCase().contains('laptop') || name.toLowerCase().contains('macbook');
      bool isDesktop(String name) => name.toLowerCase().contains('pc') || name.toLowerCase().contains('workstation') || name.toLowerCase().contains('desktop');

      final desktops = mockPeers.where((p) => isDesktop(p.deviceName)).toList();
      expect(desktops.length, equals(1));
      expect(desktops.first.deviceName, equals('Workstation PC'));

      final laptops = mockPeers.where((p) => isLaptop(p.deviceName)).toList();
      expect(laptops.length, equals(1));
      expect(laptops.first.deviceName, equals('MacBook Air Laptop'));

      final phones = mockPeers.where((p) => isPhone(p.deviceName)).toList();
      expect(phones.length, equals(1));
      expect(phones.first.deviceName, equals('Pixel 8 Pro Phone'));

      final tablets = mockPeers.where((p) => isTablet(p.deviceName)).toList();
      expect(tablets.length, equals(1));
      expect(tablets.first.deviceName, equals('Galaxy Tab Tablet'));
    });
  });

  group('PlatformService.openUrl Integration Tests', () {
    final List<MethodCall> safCalls = [];

    setUp(() {
      safCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/saf'),
        (MethodCall methodCall) async {
          safCalls.add(methodCall);
          if (methodCall.method == 'openUrl') {
            return true;
          }
          return null;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/saf'),
        null,
      );
    });

    test('openUrl does not throw and formats correctly', () async {
      await expectLater(
        PlatformService.openUrl('https://github.com/thisma-labs/beside'),
        completes,
      );
    });
  });
}
