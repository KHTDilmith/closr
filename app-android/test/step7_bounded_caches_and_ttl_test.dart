import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/constants.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Step 7: Bounded Memory Caches & Peer Endpoint Cache TTL (Android)', () {
    late Directory tempConfigDir;

    setUp(() async {
      tempConfigDir = await Directory.systemTemp.createTemp('beside_step7_and_test_');
    });

    tearDown(() async {
      try {
        if (tempConfigDir.existsSync()) {
          await tempConfigDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('PeerEndpointCache prunes untrusted entries older than 30 days while preserving trusted peers', () {
      final state = BesideState();
      final now = DateTime(2026, 11, 4, 12, 0);

      const trustedOldFp = '1111111111111111111111111111111111111111111111111111111111111111';
      const untrustedOldFp = '2222222222222222222222222222222222222222222222222222222222222222';
      const untrustedRecentFp = '3333333333333333333333333333333333333333333333333333333333333333';

      state.setTrustedPeersForTesting([
        TrustedPeer(
          fingerprint: trustedOldFp,
          deviceName: 'Trusted Desktop',
          pairedAt: BigInt.from(0),
        ),
      ]);

      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: trustedOldFp,
        deviceName: 'Trusted Desktop',
        addresses: ['192.168.1.10'],
        port: 61734,
        endpoints: ['192.168.1.10:61734'],
        deviceType: 'desktop',
        lastSeen: now.subtract(const Duration(days: 45)),
      ));

      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: untrustedOldFp,
        deviceName: 'Stale Cafe Laptop',
        addresses: ['192.168.1.20'],
        port: 61734,
        endpoints: ['192.168.1.20:61734'],
        deviceType: 'laptop',
        lastSeen: now.subtract(const Duration(days: 31)),
      ));

      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: untrustedRecentFp,
        deviceName: 'Recent Phone',
        addresses: ['192.168.1.30'],
        port: 61734,
        endpoints: ['192.168.1.30:61734'],
        deviceType: 'phone',
        lastSeen: now.subtract(const Duration(days: 5)),
      ));

      final pruned = state.prunePeerEndpointCacheForTesting(now: now);
      expect(pruned, isTrue);

      final cache = state.peerEndpointCacheForTesting;
      expect(cache.containsKey(untrustedOldFp), isFalse);
      expect(cache.containsKey(trustedOldFp), isTrue);
      expect(cache.containsKey(untrustedRecentFp), isTrue);
    });

    test('PeerEndpointCache enforces maxPeerEndpointCacheEntries (100) and evicts oldest untrusted first', () {
      final state = BesideState();
      final now = DateTime(2026, 11, 4, 12, 0);

      final trustedFp = 't'.padRight(64, '0');
      state.setTrustedPeersForTesting([
        TrustedPeer(
          fingerprint: trustedFp,
          deviceName: 'Paired Tablet',
          pairedAt: BigInt.from(0),
        ),
      ]);

      // Insert 1 trusted peer with an older timestamp
      state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
        fingerprint: trustedFp,
        deviceName: 'Paired Tablet',
        addresses: ['192.168.1.2'],
        port: 61734,
        endpoints: ['192.168.1.2:61734'],
        deviceType: 'tablet',
        lastSeen: now.subtract(const Duration(days: 20)),
      ));

      // Insert 119 untrusted peers with increasing lastSeen timestamps (oldest = index 0)
      for (var i = 0; i < 119; i++) {
        final fp = 'u${i.toString().padLeft(3, '0')}'.padRight(64, 'a');
        state.putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry(
          fingerprint: fp,
          deviceName: 'Peer $i',
          addresses: ['10.0.0.${(i % 250) + 1}'],
          port: 61734,
          endpoints: ['10.0.0.${(i % 250) + 1}:61734'],
          deviceType: 'phone',
          lastSeen: now.subtract(Duration(hours: 200 - i)),
        ));
      }

      expect(state.peerEndpointCacheForTesting.length, 120);

      final pruned = state.prunePeerEndpointCacheForTesting(now: now);
      expect(pruned, isTrue);
      expect(
        state.peerEndpointCacheForTesting.length,
        BesideConstants.maxPeerEndpointCacheEntries,
      );

      // Trusted peer is preserved even though its timestamp was older than the untrusted peers
      expect(state.peerEndpointCacheForTesting.containsKey(trustedFp), isTrue);

      // The 20 oldest untrusted peers (indices 0..19) were evicted
      for (var i = 0; i < 20; i++) {
        final evictedFp = 'u${i.toString().padLeft(3, '0')}'.padRight(64, 'a');
        expect(state.peerEndpointCacheForTesting.containsKey(evictedFp), isFalse);
      }

      // Newer untrusted peers (indices 20..118) remain cached
      final keptFp = 'u020'.padRight(64, 'a');
      expect(state.peerEndpointCacheForTesting.containsKey(keptFp), isTrue);
    });

    test('Loading peer_endpoints.json prunes expired entries and saves cleaned file to disk', () async {
      final staleFp = 'aaaa1111'.padRight(64, '0');
      final freshFp = 'bbbb2222'.padRight(64, '0');
      final now = DateTime.now();

      final file = File('${tempConfigDir.path}/peer_endpoints.json');
      await file.writeAsString(jsonEncode({
        staleFp: {
          'fingerprint': staleFp,
          'deviceName': 'Expired Peer',
          'addresses': ['192.168.1.91'],
          'port': 61734,
          'endpoints': ['192.168.1.91:61734'],
          'deviceType': 'laptop',
          'lastSeen': now.subtract(const Duration(days: 40)).toIso8601String(),
        },
        freshFp: {
          'fingerprint': freshFp,
          'deviceName': 'Active Peer',
          'addresses': ['192.168.1.92'],
          'port': 61734,
          'endpoints': ['192.168.1.92:61734'],
          'deviceType': 'phone',
          'lastSeen': now.subtract(const Duration(days: 2)).toIso8601String(),
        },
      }));

      final state = BesideState();
      state.setEndpointProberForTesting((_) async => false);
      await state.reloadSettingsForTesting(tempConfigDir.path);

      expect(state.peerEndpointCacheForTesting.containsKey(staleFp), isFalse);
      expect(state.peerEndpointCacheForTesting.containsKey(freshFp), isTrue);
    });

    test('Received text cache is bounded to maxCachedReceivedTexts (50) with FIFO eviction', () {
      final state = BesideState();

      for (var i = 0; i < 65; i++) {
        state.cacheReceivedTextForTesting('tx_$i', 'Message payload $i');
      }

      final cache = state.receivedTextCacheForTesting;
      expect(cache.length, BesideConstants.maxCachedReceivedTexts);
      expect(cache.containsKey('tx_0'), isFalse);
      expect(cache.containsKey('tx_14'), isFalse);
      expect(cache.containsKey('tx_15'), isTrue);
      expect(cache['tx_64'], 'Message payload 64');
    });

    test('Dismissed completion dialog IDs set is bounded to maxDismissedCompletionDialogIds (100)', () {
      final state = BesideState();

      for (var i = 0; i < 125; i++) {
        state.markCompletionDialogDismissedForTesting('done_$i');
      }

      final dismissed = state.dismissedCompletionDialogIdsForTesting;
      expect(dismissed.length, BesideConstants.maxDismissedCompletionDialogIds);
      expect(state.isCompletionDialogDismissed('done_0'), isFalse);
      expect(state.isCompletionDialogDismissed('done_24'), isFalse);
      expect(state.isCompletionDialogDismissed('done_25'), isTrue);
      expect(state.isCompletionDialogDismissed('done_124'), isTrue);
    });

    test('Session seen fingerprints set is bounded to maxSessionSeenFingerprints (100)', () {
      final state = BesideState();

      for (var i = 0; i < 120; i++) {
        final fp = 's${i.toString().padLeft(3, '0')}'.padRight(64, 'f');
        state.recordPeerPresenceForTesting(
          fingerprint: fp,
          deviceName: 'Transient Peer $i',
          address: '192.168.2.${(i % 250) + 1}',
          port: 61734,
        );
      }

      final seen = state.sessionSeenFingerprintsForTesting;
      expect(seen.length, BesideConstants.maxSessionSeenFingerprints);

      final oldestFp = 's000'.padRight(64, 'f');
      final newestFp = 's119'.padRight(64, 'f');
      expect(seen.contains(oldestFp), isFalse);
      expect(seen.contains(newestFp), isTrue);
    });
  });
}
