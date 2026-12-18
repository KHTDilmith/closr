import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/device_filters.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const peerFp1 = '99d978b0a1bf9eca78e1f23b3e2c527a2b59a21522bb5aea00097806ced782cc'; // THARUSHA-LOQ
  const peerFp2 = 'b3fa2c3017081f56d50c0624a9a694baadb8dcb18ff6ee0cebb849c0a425f3b1'; // nadeesh wrx
  const offlineFp = '641f051588e0bc71a9d4f0faea28ff3e306281cf074cf125cd54066a64a3d252'; // DILSHAN Laptop

  group('Peer Presence & Endpoint Liveness Tests (FR-1 / FR-2)', () {
    test('recordPeerPresence creates active manual peer entry with bound IP and preserves real device name', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      expect(state.discoveredPeers.isEmpty, isTrue);

      // Ingest presence from inbound connection
      state.recordPeerPresenceForTesting(
        fingerprint: peerFp1,
        deviceName: 'THARUSHA-LOQ',
        address: '10.242.96.120',
        port: 61734,
        isTrusted: true,
        deviceType: 'laptop',
      );

      expect(state.discoveredPeers.length, equals(1));
      final peer = state.discoveredPeers.first;
      expect(peer.fingerprint, equals(peerFp1));
      expect(peer.deviceName, equals('THARUSHA-LOQ'));
      expect(peer.addresses, contains('10.242.96.120'));
      expect(peer.endpoints, contains('10.242.96.120:61734'));
      expect(peer.isTrusted, isTrue);
      expect(state.isManualPeer(peer), isTrue);

      // Subsequent event with fallback 'Closr Device' name or empty address must not overwrite real name
      state.recordPeerPresenceForTesting(
        fingerprint: peerFp1,
        deviceName: 'Closr Device',
        address: null,
        isTrusted: true,
      );
      expect(state.discoveredPeers.first.deviceName, equals('THARUSHA-LOQ'));
      expect(state.discoveredPeers.first.addresses, contains('10.242.96.120'));

      // Visible in discovery and sending views
      final visible = state.visiblePeers(status: DeviceStatusFilter.nearby);
      expect(visible.length, equals(1));
      expect(visible.first.fingerprint, equals(peerFp1));
    });

    test('Paired peer survives mDNS peerLost ONLY when TCP probe confirms it is still reachable', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      state.setEndpointProberForTesting((addr) async => addr == '10.242.96.114:63710');
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(
          deviceName: 'nadeesh wrx',
          fingerprint: peerFp2,
          pairedAt: BigInt.from(1793093516),
        ),
      ]);

      // 1. Initially discovered via mDNS
      state.applyDiscoveryEventForTesting(
        const rust_api.DiscoveryEvent(
          eventType: rust_api.DiscoveryEventType.peerFound,
          peer: rust_api.DiscoveredPeerCard(
            instanceName: 'beside-nadeesh._beside._tcp.local.',
            deviceName: 'nadeesh wrx',
            fingerprint: peerFp2,
            addresses: ['10.242.96.114'],
            port: 63710,
            pairingOpen: false,
            isTrusted: true,
            deviceType: 'phone',
            endpoints: ['10.242.96.114:63710'],
          ),
        ),
      );

      expect(state.discoveredPeers.length, equals(1));
      expect(state.isManualPeer(state.discoveredPeers.first), isFalse);

      // 2. Wi-Fi multicast drop occurs while peer is still reachable over TCP
      state.applyDiscoveryEventForTesting(
        const rust_api.DiscoveryEvent(
          eventType: rust_api.DiscoveryEventType.peerLost,
          fingerprint: peerFp2,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // 3. Peer is retained in _manualPeers because TCP probe succeeded
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.fingerprint, equals(peerFp2));
      expect(state.discoveredPeers.first.addresses, contains('10.242.96.114'));
      expect(state.isManualPeer(state.discoveredPeers.first), isTrue);
    });

    test('Offline paired peer (e.g. DILSHAN Laptop) is removed on peerLost when TCP probe fails', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      state.setEndpointProberForTesting((_) async => false);
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(
          deviceName: 'DILSHAN Laptop',
          fingerprint: offlineFp,
          pairedAt: BigInt.from(1792917226),
        ),
      ]);

      state.applyDiscoveryEventForTesting(
        const rust_api.DiscoveryEvent(
          eventType: rust_api.DiscoveryEventType.peerFound,
          peer: rust_api.DiscoveredPeerCard(
            instanceName: 'beside-dilshan._beside._tcp.local.',
            deviceName: 'DILSHAN Laptop',
            fingerprint: offlineFp,
            addresses: ['172.28.1.211'],
            port: 59434,
            pairingOpen: false,
            isTrusted: true,
            deviceType: 'laptop',
            endpoints: ['172.28.1.211:59434'],
          ),
        ),
      );
      expect(state.discoveredPeers.length, equals(1));

      // Peer goes offline and TCP probe returns false
      state.applyDiscoveryEventForTesting(
        const rust_api.DiscoveryEvent(
          eventType: rust_api.DiscoveryEventType.peerLost,
          fingerprint: offlineFp,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Must NOT remain as a ghost device in discoveredPeers or visiblePeers
      expect(state.discoveredPeers, isEmpty);
      expect(state.visiblePeers(), isEmpty);
    });

    test('Startup endpoint cache only surfaces reachable peers and never shows offline cached peers', () async {
      final tempDir = Directory.systemTemp.createTempSync('beside_test_presence_');
      try {
        final cacheFile = File('${tempDir.path}/peer_endpoints.json');
        await cacheFile.writeAsString(jsonEncode({
          offlineFp: {
            'fingerprint': offlineFp,
            'deviceName': 'DILSHAN Laptop',
            'addresses': ['172.28.1.211'],
            'port': 59434,
            'endpoints': ['172.28.1.211:59434'],
            'deviceType': 'laptop',
            'lastSeen': '2026-10-28T18:37:48.608504',
          },
          peerFp2: {
            'fingerprint': peerFp2,
            'deviceName': 'nadeesh wrx',
            'addresses': ['10.242.96.114'],
            'port': 63710,
            'endpoints': ['10.242.96.114:63710'],
            'deviceType': 'phone',
            'lastSeen': DateTime.now().toIso8601String(),
          },
        }));

        final state = BesideState();
        // Only nadeesh wrx (10.242.96.114:63710) is online; DILSHAN Laptop (172.28.1.211) is offline
        state.setEndpointProberForTesting((addr) async => addr == '10.242.96.114:63710');
        state.setTrustedPeersForTesting([
          rust_api.TrustedPeer(
            deviceName: 'DILSHAN Laptop',
            fingerprint: offlineFp,
            pairedAt: BigInt.from(1792917226),
          ),
          rust_api.TrustedPeer(
            deviceName: 'nadeesh wrx',
            fingerprint: peerFp2,
            pairedAt: BigInt.from(1793093516),
          ),
        ]);

        await state.reloadSettingsForTesting(tempDir.path);

        // Only the reachable peer is shown; offline DILSHAN Laptop is NOT shown
        expect(state.discoveredPeers.length, equals(1));
        final seeded = state.discoveredPeers.first;
        expect(seeded.fingerprint, equals(peerFp2));
        expect(seeded.deviceName, equals('nadeesh wrx'));
        expect(seeded.addresses, contains('10.242.96.114'));
        expect(
          state.discoveredPeers.any((p) => p.fingerprint == offlineFp),
          isFalse,
        );
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });
}
