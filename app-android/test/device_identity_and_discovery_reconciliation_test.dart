import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/device_filters.dart';
import 'package:app_android/models/rebind_decision.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Device Identity & Stable Fingerprint Tests', () {
    test('Peer rename updates the existing record in BesideState without duplicating', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      expect(state.discoveredPeers.isEmpty, isTrue);

      const fp = '4332a57e31d30d4fb9516dcb2ff4f04d1e6be165087d585d8948e54064c22311';

      // 1. Initial discovery event: "Phone Old Name"
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-4332a57e._beside._tcp.local.',
            deviceName: 'My Phone Old',
            addresses: ['192.168.1.100'],
            port: 61734,
            pairingOpen: false,
            isTrusted: true,
            fingerprint: fp,
            deviceType: 'phone',
            endpoints: ['192.168.1.100:61734'],
          ),
        ),
      );

      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.deviceName, equals('My Phone Old'));
      expect(state.discoveredPeers.first.fingerprint, equals(fp));
      expect(state.discoveredPeers.first.isTrusted, isTrue);

      // 2. Device is renamed on the remote side to "My Phone New"
      // Even if the instance name or display name changes, the fingerprint is unchanged
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-4332a57e._beside._tcp.local.',
            deviceName: 'My Phone New',
            addresses: ['192.168.1.100'],
            port: 61734,
            pairingOpen: false,
            isTrusted: true,
            fingerprint: fp,
            deviceType: 'phone',
            endpoints: ['192.168.1.100:61734'],
          ),
        ),
      );

      // Must update in place, NOT create a second peer
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.deviceName, equals('My Phone New'));
      expect(state.discoveredPeers.first.fingerprint, equals(fp));
      expect(state.discoveredPeers.first.isTrusted, isTrue);
    });

    test('Discovery lost event removes the peer from discovered list', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const fp = '1111222233334444555566667777888811112222333344445555666677778888';

      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-11112222._beside._tcp.local.',
            deviceName: 'Laptop Test',
            addresses: ['192.168.1.102'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: fp,
            deviceType: 'laptop',
            endpoints: ['192.168.1.102:61734'],
          ),
        ),
      );
      expect(state.discoveredPeers.length, equals(1));

      // Peer lost event
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerLost,
          instanceName: 'beside-11112222._beside._tcp.local.',
          fingerprint: fp,
        ),
      );
      expect(state.discoveredPeers.isEmpty, isTrue);
    });
  });

  group('Device Filter Tests (Type & Status)', () {
    final testPeers = [
      const DiscoveredPeerCard(
        instanceName: 'peer-phone',
        deviceName: 'Workstation Phone', // Note: name says Workstation, but type is phone!
        fingerprint: '1111111111111111111111111111111111111111111111111111111111111111',
        addresses: ['192.168.1.51'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'phone',
        endpoints: ['192.168.1.51:61734'],
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-laptop',
        deviceName: 'MacBook Air',
        fingerprint: '2222222222222222222222222222222222222222222222222222222222222222',
        addresses: ['192.168.1.52'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'laptop',
        endpoints: ['192.168.1.52:61734'],
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-desktop',
        deviceName: 'Gaming Rig',
        fingerprint: '3333333333333333333333333333333333333333333333333333333333333333',
        addresses: ['192.168.1.53'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'desktop',
        endpoints: ['192.168.1.53:61734'],
      ),
      const DiscoveredPeerCard(
        instanceName: 'peer-tablet',
        deviceName: 'Galaxy Tab S9',
        fingerprint: '4444444444444444444444444444444444444444444444444444444444444444',
        addresses: ['192.168.1.54'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'tablet',
        endpoints: ['192.168.1.54:61734'],
      ),
    ];

    test('peerCategory relies strictly on advertised deviceType, never name', () {
      // The device named "Workstation Phone" advertised "phone"
      expect(peerCategory(testPeers[0]), equals('phone'));
      expect(peerCategory(testPeers[1]), equals('laptop'));
      expect(peerCategory(testPeers[2]), equals('desktop'));
      expect(peerCategory(testPeers[3]), equals('tablet'));

      // Unknown device type defaults to unknown
      const unknownPeer = DiscoveredPeerCard(
        instanceName: 'peer-unk',
        deviceName: 'Custom Device',
        fingerprint: '5555555555555555555555555555555555555555555555555555555555555555',
        addresses: ['192.168.1.55'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'smart_fridge',
        endpoints: ['192.168.1.55:61734'],
      );
      expect(peerCategory(unknownPeer), equals('unknown'));
    });

    test('Primary filters: All, Phones, Laptops, Desktops, Tablets', () {
      final all = applyDeviceFilters(testPeers, type: DeviceTypeFilter.all);
      expect(all.length, equals(4));

      final phones = applyDeviceFilters(testPeers, type: DeviceTypeFilter.phone);
      expect(phones.length, equals(1));
      expect(phones.first.deviceName, equals('Workstation Phone'));

      final laptops = applyDeviceFilters(testPeers, type: DeviceTypeFilter.laptop);
      expect(laptops.length, equals(1));
      expect(laptops.first.deviceName, equals('MacBook Air'));

      final desktops = applyDeviceFilters(testPeers, type: DeviceTypeFilter.desktop);
      expect(desktops.length, equals(1));
      expect(desktops.first.deviceName, equals('Gaming Rig'));

      final tablets = applyDeviceFilters(testPeers, type: DeviceTypeFilter.tablet);
      expect(tablets.length, equals(1));
      expect(tablets.first.deviceName, equals('Galaxy Tab S9'));
    });

    test('Secondary filters: Nearby, Paired, Not Paired', () {
      final nearby = applyDeviceFilters(testPeers, status: DeviceStatusFilter.nearby);
      expect(nearby.length, equals(4)); // all 4 are online

      final paired = applyDeviceFilters(testPeers, status: DeviceStatusFilter.paired);
      expect(paired.length, equals(2));
      expect(paired.map((p) => p.deviceName), containsAll(['Workstation Phone', 'Gaming Rig']));

      final notPaired = applyDeviceFilters(testPeers, status: DeviceStatusFilter.notPaired);
      expect(notPaired.length, equals(2));
      expect(notPaired.map((p) => p.deviceName), containsAll(['MacBook Air', 'Galaxy Tab S9']));
    });

    test('Combined primary and secondary filters with counts', () {
      // Phones that are Paired
      final pairedPhones = applyDeviceFilters(
        testPeers,
        type: DeviceTypeFilter.phone,
        status: DeviceStatusFilter.paired,
      );
      expect(pairedPhones.length, equals(1));
      expect(pairedPhones.first.deviceName, equals('Workstation Phone'));

      // Count checks
      expect(countForType(testPeers, DeviceTypeFilter.phone, status: DeviceStatusFilter.nearby), equals(1));
      expect(countForType(testPeers, DeviceTypeFilter.all, status: DeviceStatusFilter.paired), equals(2));
      expect(countForStatus(testPeers, DeviceStatusFilter.paired, type: DeviceTypeFilter.all), equals(2));
      expect(countForStatus(testPeers, DeviceStatusFilter.notPaired, type: DeviceTypeFilter.laptop), equals(1));
    });
  });

  group('Direct IP & Hotspot Reconciliation Tests', () {
    test('injectManualPeer adds synthetic peer with isManualPeer true', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const manualPeer = DiscoveredPeerCard(
        instanceName: 'manual-192.168.43.1-61734',
        deviceName: '192.168.43.1 (Manual)',
        fingerprint: '0000000000000000000000000000000000000000000000000000000000000000',
        addresses: ['192.168.43.1'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'unknown',
        endpoints: ['192.168.43.1:61734'],
      );

      state.injectManualPeer(manualPeer);
      expect(state.discoveredPeers.length, equals(1));
      expect(state.isManualPeer(manualPeer), isTrue);

      // When mDNS discovers the actual peer at the same IP, BesideState drops the manual duplicate
      const mdnsPeerFp = 'aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899';
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-aabbccdd._beside._tcp.local.',
            deviceName: 'Hotspot Host Phone',
            addresses: ['192.168.43.1'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: mdnsPeerFp,
            deviceType: 'phone',
            endpoints: ['192.168.43.1:61734'],
          ),
        ),
      );

      // Must contain only 1 logical device (the discovered mDNS peer, not the manual placeholder)
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.deviceName, equals('Hotspot Host Phone'));
      expect(state.discoveredPeers.first.fingerprint, equals(mdnsPeerFp));
    });

    test('adoptPairedManualPeer upgrades placeholder fingerprint upon successful pairing', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const manualPeer = DiscoveredPeerCard(
        instanceName: 'manual-192.168.43.50-61734',
        deviceName: '192.168.43.50 (Manual)',
        fingerprint: '0000000000000000000000000000000000000000000000000000000000000000',
        addresses: ['192.168.43.50'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'unknown',
        endpoints: ['192.168.43.50:61734'],
      );

      state.injectManualPeer(manualPeer);
      expect(state.discoveredPeers.first.fingerprint, startsWith('00000000'));
      expect(state.discoveredPeers.first.isTrusted, isFalse);

      const verifiedFp = 'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';
      state.adoptPairedManualPeer(
        manualPeer,
        fingerprint: verifiedFp,
        deviceName: 'Pixel Tablet',
      );

      expect(state.discoveredPeers.length, equals(1));
      final upgraded = state.discoveredPeers.first;
      expect(upgraded.fingerprint, equals(verifiedFp));
      expect(upgraded.deviceName, equals('Pixel Tablet'));
      expect(upgraded.isTrusted, isTrue);
    });
  });

  group('Active Devices Discovery & Filtering Tests', () {
    test('visiblePeers strictly displays only active devices and never offline placeholders', () {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      // No active peers
      expect(state.visiblePeers(status: DeviceStatusFilter.nearby).isEmpty, isTrue);

      // Offline paired devices are preserved in trustedPeers for management in Settings,
      // but are never injected into active discovery or sending views.
      final pairedList = state.visiblePeers(status: DeviceStatusFilter.paired);
      expect(pairedList.isEmpty, isTrue);
    });
  });

  group('Discovery Stream Lifecycle, Staleness & Recovery Tests', () {
    test('DiscoveryReset marks peers as unconfirmed instead of wiping them (zero flicker), and sweeps after grace', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const mdnsFp = '1111111122222222333333334444444455555555666666667777777788888888';
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-11111111._beside._tcp.local.',
            deviceName: 'Stale Ghost Device',
            addresses: ['192.168.1.55'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: mdnsFp,
            deviceType: 'phone',
            endpoints: ['192.168.1.55:61734'],
          ),
        ),
      );

      const manualPeer = DiscoveredPeerCard(
        instanceName: 'manual-192.168.1.99-61734',
        deviceName: '192.168.1.99 (Manual)',
        fingerprint: 'manual-placeholder-fp',
        addresses: ['192.168.1.99'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
        deviceType: 'unknown',
        endpoints: ['192.168.1.99:61734'],
      );
      state.injectManualPeer(manualPeer);

      expect(state.discoveredPeers.length, equals(2));

      // Emulate Rust stream startup emitting DiscoveryReset
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.discoveryReset,
        ),
      );

      // ZERO FLICKER: Discovered peer is NOT wiped out immediately!
      expect(state.discoveredPeers.length, equals(2), reason: 'DiscoveryReset must not flash UI empty');
      expect(state.unconfirmedPeerFingerprintsForTesting.contains(mdnsFp), isTrue);
      // Manual peer is never unconfirmed
      expect(state.unconfirmedPeerFingerprintsForTesting.contains('manual-placeholder-fp'), isFalse);

      // Wait for the 6-second grace window to expire
      await Future.delayed(const Duration(milliseconds: 6100));

      // Now unconfirmed peer has been cleanly swept, manual peer remains intact
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.fingerprint, equals('manual-placeholder-fp'));
    });

    test('DiscoveryReset keeps re-announced peer and does not sweep it', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const mdnsFp = '2222222233333333444444445555555566666666777777778888888899999999';
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-22222222._beside._tcp.local.',
            deviceName: 'Active Peer',
            addresses: ['192.168.1.56'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: mdnsFp,
            deviceType: 'laptop',
            endpoints: ['192.168.1.56:61734'],
          ),
        ),
      );

      expect(state.discoveredPeers.length, equals(1));

      // Emulate reset
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.discoveryReset,
        ),
      );

      expect(state.discoveredPeers.length, equals(1));
      expect(state.unconfirmedPeerFingerprintsForTesting.contains(mdnsFp), isTrue);

      // Active peer re-announces 200ms later
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-22222222._beside._tcp.local.',
            deviceName: 'Active Peer (Re-announced)',
            addresses: ['192.168.1.56'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: mdnsFp,
            deviceType: 'laptop',
            endpoints: ['192.168.1.56:61734'],
          ),
        ),
      );

      // Re-announcement confirms the peer
      expect(state.unconfirmedPeerFingerprintsForTesting.contains(mdnsFp), isFalse);

      // Wait past grace window
      await Future.delayed(const Duration(milliseconds: 6100));

      // Confirmed peer was NOT swept
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.deviceName, equals('Active Peer (Re-announced)'));
    });

    test('stopDiscovery keeps last known list intact (marked unconfirmed) without leaving UI empty', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();

      const mdnsFp = '3333333344444444555555556666666677777777888888889999999900000000';
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-33333333._beside._tcp.local.',
            deviceName: 'Backgrounded Phone',
            addresses: ['192.168.1.60'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            fingerprint: mdnsFp,
            deviceType: 'phone',
            endpoints: ['192.168.1.60:61734'],
          ),
        ),
      );

      expect(state.discoveredPeers.length, equals(1));

      // Emulate stopDiscovery (e.g. app backgrounding)
      await state.stopDiscovery();

      expect(state.isDiscovering, isFalse);
      // Must NOT leave the UI empty!
      expect(state.discoveredPeers.length, equals(1), reason: 'UI must retain last known peers when backgrounded');
      expect(state.discoveredPeers.first.deviceName, equals('Backgrounded Phone'));
    });

    test('Discovery stopped event updates discovering flag and notifies UI', () {
      final state = BesideState();
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.discoveryStopped,
        ),
      );
      expect(state.isDiscovering, isFalse);
    });
  });

  group('Rebind Decision Evaluator Hysteresis & Transfer Protection Tests', () {
    test('Non-stale binding never triggers rebind', () {
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: false,
        consecutiveStaleCount: 5,
        isTransferActive: false,
        lastRebindAt: null,
        now: DateTime.now(),
      );
      expect(decision, equals(RebindAction.none));
    });

    test('Single stale check waits for hysteresis (consecutive checks < 2)', () {
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: true,
        consecutiveStaleCount: 1, // Only 1 check
        isTransferActive: false,
        lastRebindAt: null,
        now: DateTime.now(),
      );
      expect(decision, equals(RebindAction.none));
    });

    test('Two consecutive stale checks trigger rebind when cooldown satisfied and no transfer active', () {
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: true,
        consecutiveStaleCount: 2,
        isTransferActive: false,
        lastRebindAt: null,
        now: DateTime.now(),
      );
      expect(decision, equals(RebindAction.rebindNow));
    });

    test('Rebind is suppressed when within minimum rebind cooldown interval (< 15s)', () {
      final now = DateTime.now();
      final lastRebind = now.subtract(const Duration(seconds: 10)); // 10s < 15s
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: true,
        consecutiveStaleCount: 3,
        isTransferActive: false,
        lastRebindAt: lastRebind,
        now: now,
      );
      expect(decision, equals(RebindAction.none));
    });

    test('Rebind is deferred when active transfer is in progress', () {
      final now = DateTime.now();
      final lastRebind = now.subtract(const Duration(seconds: 20)); // Cooldown satisfied
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: true,
        consecutiveStaleCount: 2,
        isTransferActive: true, // Active transfer in progress!
        lastRebindAt: lastRebind,
        now: now,
      );
      expect(decision, equals(RebindAction.deferTransferInProgress));
    });

    test('Deferred rebind becomes rebindNow once transfer finishes', () {
      final now = DateTime.now();
      final lastRebind = now.subtract(const Duration(seconds: 20));
      final decision = RebindDecisionEvaluator.evaluate(
        isStale: true,
        consecutiveStaleCount: 2,
        isTransferActive: false, // Transfer completed
        lastRebindAt: lastRebind,
        now: now,
      );
      expect(decision, equals(RebindAction.rebindNow));
    });

    test('Listener recovers immediately when unbound (!_isListening) after Wi-Fi reconnects', () async {
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        receivingPaused: false,
        isListening: false, // Listener failed to bind while Wi-Fi was disconnected
      );

      var rebindCount = 0;
      var isStale = false;
      state.setBindingStaleCheckerForTesting(() async => isStale);
      state.setRebindExecutorForTesting(() async {
        rebindCount++;
        state.setListeningForTesting(true);
      });

      // 1. While Wi-Fi is still offline, is_listener_binding_stale returns false (unbound + no LAN IP)
      await state.checkBindingAndMaybeRebindForTesting();
      expect(rebindCount, equals(0));
      expect(state.isListening, isFalse);

      // 2. Wi-Fi reconnects -> is_listener_binding_stale returns true.
      // Because !_isListening, BesideState must recover on the very first check without waiting for 2 checks!
      isStale = true;
      await state.checkBindingAndMaybeRebindForTesting();
      expect(rebindCount, equals(1));
      expect(state.isListening, isTrue);
    });

    test('Platform network change callback triggers immediate rebind when binding is stale', () async {
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        receivingPaused: false,
        isListening: true,
      );

      var rebindCount = 0;
      state.setBindingStaleCheckerForTesting(() async => true);
      state.setRebindExecutorForTesting(() async {
        rebindCount++;
      });

      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebindCount, equals(1));
    });

    test('Repeated Wi-Fi disconnect and reconnect cycles (same IP and changed IP) recover peer cleanly', () async {
      final state = BesideState();
      state.clearDiscoveredPeersForTesting();
      state.setEndpointProberForTesting((_) async => false);

      const fp = '9999999988888888777777776666666655555555444444443333333322222222';

      // Cycle 1: Initial discovery at 192.168.1.20, then disconnect, then reconnect with SAME IP
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-9999999988888888._beside._tcp.local.',
            deviceName: 'Android Phone',
            fingerprint: fp,
            addresses: ['192.168.1.20'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            deviceType: 'phone',
            endpoints: ['192.168.1.20:61734'],
          ),
        ),
      );
      expect(state.discoveredPeers.length, equals(1));

      // Disconnect
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerLost,
          fingerprint: fp,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(state.discoveredPeers, isEmpty);

      // Reconnect on same IP 192.168.1.20
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-9999999988888888._beside._tcp.local.',
            deviceName: 'Android Phone',
            fingerprint: fp,
            addresses: ['192.168.1.20'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            deviceType: 'phone',
            endpoints: ['192.168.1.20:61734'],
          ),
        ),
      );
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.addresses, equals(['192.168.1.20']));

      // Cycle 2: Disconnect again, then reconnect with DIFFERENT IP 192.168.1.77
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerLost,
          fingerprint: fp,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(state.discoveredPeers, isEmpty);

      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-9999999988888888._beside._tcp.local.',
            deviceName: 'Android Phone',
            fingerprint: fp,
            addresses: ['192.168.1.77'],
            port: 61734,
            pairingOpen: false,
            isTrusted: false,
            deviceType: 'phone',
            endpoints: ['192.168.1.77:61734'],
          ),
        ),
      );
      expect(state.discoveredPeers.length, equals(1));
      expect(state.discoveredPeers.first.addresses, equals(['192.168.1.77']));
      expect(state.discoveredPeers.first.endpoints, equals(['192.168.1.77:61734']));
    });
  });

  group('Scenario C: HomeScreen Section Navigation Tests', () {
    testWidgets('Switching to another section and returning to Home tab triggers refreshDiscovery', (tester) async {
      final spyState = RefreshSpyState();
      spyState.clearDiscoveredPeersForTesting();
      spyState.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Pixel 8',
          fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
        ),
      );
      spyState.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );

      // Configure a mobile viewport (< 960px width) so bottomNavigationBar is rendered
      tester.view.physicalSize = const Size(600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: spyState),
        ),
      );
      await tester.pumpAndSettle();

      final initialRefreshCount = spyState.refreshCallCount;

      // Tap on Activity tab (label 'Activity')
      final activityTab = find.text('Activity');
      expect(activityTab, findsOneWidget);
      await tester.tap(activityTab);
      await tester.pumpAndSettle();

      // Tap back on Home tab (label 'Home')
      final homeTab = find.text('Home');
      expect(homeTab, findsOneWidget);
      await tester.tap(homeTab);
      await tester.pumpAndSettle();

      // Verifies that returning to Home explicitly called refreshDiscovery
      expect(spyState.refreshCallCount, greaterThan(initialRefreshCount));
    });
  });
}

class RefreshSpyState extends BesideState {
  int refreshCallCount = 0;

  @override
  Future<void> refreshDiscovery() async {
    refreshCallCount++;
  }
}
