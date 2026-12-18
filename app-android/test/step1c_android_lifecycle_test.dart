import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fgsChannel = MethodChannel('com.beside.app/foreground_service');
  const safChannel = MethodChannel('com.beside.app/saf');
  const locksChannel = MethodChannel('com.beside.app/network_locks');

  final List<MethodCall> fgsCalls = [];
  final List<MethodCall> safCalls = [];
  final List<MethodCall> locksCalls = [];

  rust_api.AppMultiPeerProgressEvent makeEvent({
    required rust_api.AppMultiPeerEventType eventType,
    required String sessionId,
    String transferId = '',
    String peerFingerprint = '',
    String peerName = '',
    String peerAddr = '',
    int bytesTransferred = 0,
    int totalBytes = 0,
    double speedMbps = 0.0,
    int totalFiles = 1,
    String? message,
    String? error,
    List<String>? failedFiles,
  }) {
    return rust_api.AppMultiPeerProgressEvent(
      eventType: eventType,
      sessionId: sessionId,
      transferId: transferId,
      peerFingerprint: peerFingerprint,
      peerName: peerName,
      peerAddr: peerAddr,
      bytesTransferred: BigInt.from(bytesTransferred),
      totalBytes: BigInt.from(totalBytes),
      speedMbps: speedMbps,
      totalFiles: totalFiles,
      message: message,
      error: error,
      failedFiles: failedFiles,
    );
  }

  group('Step 1c: Android Foreground Service Aggregation, Ref-Counted Staging & Orphan Sweep', () {
    late BesideState state;
    late Directory tempDir;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      fgsCalls.clear();
      safCalls.clear();
      locksCalls.clear();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fgsChannel, (MethodCall call) async {
        fgsCalls.add(call);
        return true;
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, (MethodCall call) async {
        safCalls.add(call);
        return true;
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(locksChannel, (MethodCall call) async {
        locksCalls.add(call);
        return true;
      });

      tempDir = await Directory.systemTemp.createTemp('step1c_test_');
      state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path, saveDirectory: tempDir.path);
    });

    tearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fgsChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(safChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(locksChannel, null);

      state.dispose();
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('Foreground service starts on first job, aggregates progress across multiple jobs, and stops only on last job completion', () async {
      final dummyFile1 = File('${tempDir.path}/test1.bin')..writeAsBytesSync([1, 2, 3, 4]);
      final dummyFile2 = File('${tempDir.path}/test2.bin')..writeAsBytesSync([5, 6, 7, 8]);

      final peerA = const rust_api.DiscoveredPeerCard(
        instanceName: 'Pixel 8',
        deviceName: 'Pixel 8',
        deviceType: 'phone',
        fingerprint: 'fp-pixel-8',
        addresses: ['192.168.1.10'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        endpoints: ['192.168.1.10:52520'],
      );

      final peerB = const rust_api.DiscoveredPeerCard(
        instanceName: 'Galaxy Tab',
        deviceName: 'Galaxy Tab',
        deviceType: 'tablet',
        fingerprint: 'fp-galaxy-tab',
        addresses: ['192.168.1.11'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        endpoints: ['192.168.1.11:52520'],
      );

      final controller = StreamController<rust_api.AppMultiPeerProgressEvent>.broadcast();

      // Start multi-peer transfer
      final sessionFuture = state.startMultiPeerSendJob(
        peers: [peerA, peerB],
        items: [
          rust_api.AppBatchSendItem(localPath: dummyFile1.path, relpath: 'test1.bin'),
          rust_api.AppBatchSendItem(localPath: dummyFile2.path, relpath: 'test2.bin'),
        ],
        totalBytes: 8,
        testStreamOverride: controller.stream,
      );

      final sessionId = await sessionFuture;

      // 1. First job should have initiated startTransfer on foreground service
      final startTransferCalls = fgsCalls.where((c) => c.method == 'startTransfer').toList();
      expect(startTransferCalls.length, equals(1));
      expect(startTransferCalls.first.arguments['fileName'], contains('Batch (2 files)'));

      // Both jobs should be in queued status initially
      expect(state.activeJobs.length, equals(2));
      final jobs = state.activeJobs.values.toList();
      final jobA = jobs.firstWhere((j) => j.peerFingerprint == 'fp-pixel-8');
      final jobB = jobs.firstWhere((j) => j.peerFingerprint == 'fp-galaxy-tab');

      // 2. Peer A starts transferring
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.transferring,
        sessionId: sessionId,
        transferId: jobA.id,
        peerFingerprint: 'fp-pixel-8',
        peerName: 'Pixel 8',
        bytesTransferred: 2,
        totalBytes: 4,
        speedMbps: 10.0,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 3. Peer B also starts transferring
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.transferring,
        sessionId: sessionId,
        transferId: jobB.id,
        peerFingerprint: 'fp-galaxy-tab',
        peerName: 'Galaxy Tab',
        bytesTransferred: 3,
        totalBytes: 4,
        speedMbps: 15.0,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Verify aggregated notification progress
      final updateCalls = fgsCalls.where((c) => c.method == 'updateProgress').toList();
      expect(updateCalls.isNotEmpty, isTrue);
      final lastUpdate = updateCalls.last;
      // Both jobs are active: title reflects multi-device sharing
      expect(lastUpdate.arguments['fileName'], contains('Sharing with 2 devices'));
      // Aggregated bytes transferred: 2 + 3 = 5
      expect(lastUpdate.arguments['bytesTransferred'], equals(5));
      // Aggregated total bytes: 4 + 4 = 8
      expect(lastUpdate.arguments['totalBytes'], equals(8));
      // Aggregated speed: 10.0 + 15.0 = 25.0
      expect(lastUpdate.arguments['speedMbps'], closeTo(25.0, 0.001));

      // 4. Peer A completes
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.success,
        sessionId: sessionId,
        transferId: jobA.id,
        peerFingerprint: 'fp-pixel-8',
        peerName: 'Pixel 8',
        message: 'Delivered',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(jobA.status, equals(TransferJobStatus.completed));
      expect(jobB.status, equals(TransferJobStatus.transferring));
      // stopTransfer must NOT have been called yet because jobB is still active!
      expect(fgsCalls.where((c) => c.method == 'stopTransfer').isEmpty, isTrue);

      // Notification now shows progress for the remaining active transfer
      final afterJobAUpdate = fgsCalls.where((c) => c.method == 'updateProgress').last;
      expect(afterJobAUpdate.arguments['fileName'], isNot(contains('Sharing with 2 devices')));

      // 5. Peer B completes
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.success,
        sessionId: sessionId,
        transferId: jobB.id,
        peerFingerprint: 'fp-galaxy-tab',
        peerName: 'Galaxy Tab',
        message: 'Delivered',
      ));
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.sessionCompleted,
        sessionId: sessionId,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(jobB.status, equals(TransferJobStatus.completed));
      // Both jobs reached terminal state -> stopTransfer must be called!
      final stopCalls = fgsCalls.where((c) => c.method == 'stopTransfer').toList();
      expect(stopCalls.length, equals(1));

      await controller.close();
    });

    test('Reference-counted shareStagingDir cleanup deletes directory ONLY after all session jobs are dismissed', () async {
      final stagingDirPath = '${tempDir.path}/beside_share_test123';
      Directory(stagingDirPath).createSync();
      File('$stagingDirPath/file.txt').writeAsStringSync('staging content');

      final peerA = const rust_api.DiscoveredPeerCard(
        instanceName: 'Pixel 8',
        deviceName: 'Pixel 8',
        deviceType: 'phone',
        fingerprint: 'fp-pixel-8',
        addresses: ['192.168.1.10'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        endpoints: ['192.168.1.10:52520'],
      );

      final peerB = const rust_api.DiscoveredPeerCard(
        instanceName: 'Galaxy Tab',
        deviceName: 'Galaxy Tab',
        deviceType: 'tablet',
        fingerprint: 'fp-galaxy-tab',
        addresses: ['192.168.1.11'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        endpoints: ['192.168.1.11:52520'],
      );

      final controller = StreamController<rust_api.AppMultiPeerProgressEvent>.broadcast();

      final sessionId = await state.startMultiPeerSendJob(
        peers: [peerA, peerB],
        items: [
          rust_api.AppBatchSendItem(localPath: '$stagingDirPath/file.txt', relpath: 'file.txt'),
        ],
        totalBytes: 15,
        shareStagingDir: stagingDirPath,
        testStreamOverride: controller.stream,
      );

      // Verify sessionStagingDirs records the staging path
      expect(state.sessionStagingDirsForTesting[sessionId], equals(stagingDirPath));

      final jobs = state.activeJobs.values.toList();
      final jobA = jobs.firstWhere((j) => j.peerFingerprint == 'fp-pixel-8');
      final jobB = jobs.firstWhere((j) => j.peerFingerprint == 'fp-galaxy-tab');

      // Peer A completes
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.success,
        sessionId: sessionId,
        transferId: jobA.id,
        peerFingerprint: 'fp-pixel-8',
        peerName: 'Pixel 8',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Even if sessionCompleted event arrives from Rust core, cleanup must NOT happen yet!
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.sessionCompleted,
        sessionId: sessionId,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Assert no cleanupShareStaging call yet
      expect(safCalls.where((c) => c.method == 'cleanupShareStaging').isEmpty, isTrue);
      expect(state.sessionStagingDirsForTesting.containsKey(sessionId), isTrue);

      // Dismiss job A only while job B is still in progress
      state.dismissActiveJob(jobA.id);
      expect(state.activeJobs.containsKey(jobA.id), isFalse);
      expect(state.activeJobs.containsKey(jobB.id), isTrue);

      // Cleanup must NOT happen because job B is still in the session
      expect(safCalls.where((c) => c.method == 'cleanupShareStaging').isEmpty, isTrue);

      // Peer B finishes (terminal state: failed)
      controller.add(makeEvent(
        eventType: rust_api.AppMultiPeerEventType.failed,
        sessionId: sessionId,
        transferId: jobB.id,
        peerFingerprint: 'fp-galaxy-tab',
        peerName: 'Galaxy Tab',
        error: 'Connection reset',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(jobB.status, equals(TransferJobStatus.failed));
      // Still in activeJobs (not dismissed yet) -> no cleanup yet
      expect(safCalls.where((c) => c.method == 'cleanupShareStaging').isEmpty, isTrue);
      expect(state.sessionStagingDirsForTesting.containsKey(sessionId), isTrue);

      // User dismisses job B (or dismisses session)
      state.dismissActiveJob(jobB.id);

      // Now all jobs are dismissed -> cleanupShareStaging MUST be called
      final cleanupCalls = safCalls.where((c) => c.method == 'cleanupShareStaging').toList();
      expect(cleanupCalls.length, equals(1));
      expect(cleanupCalls.first.arguments['stagingDir'], equals(stagingDirPath));
      expect(state.sessionStagingDirsForTesting.containsKey(sessionId), isFalse);

      await controller.close();
    });

    test('Startup orphan sweep runs only when no active jobs exist and passes 1-hour maxAge', () async {
      // 1. When an active job exists, sweep is skipped
      final activeJob = ActiveTransferJob(
        id: 'tx-running',
        direction: TransferDirection.sending,
        peerName: 'Nearby Phone',
        peerFingerprint: 'fp-phone',
        title: 'video.mp4',
        totalBytes: 1000000,
        status: TransferJobStatus.transferring,
      );
      state.setActiveJobForTesting(activeJob);

      expect(state.hasActiveTransfers, isTrue);
      await state.sweepOrphanStagingDirsIfNeeded();

      // No sweep should have occurred
      expect(safCalls.where((c) => c.method == 'sweepOrphanStagingDirs').isEmpty, isTrue);

      // 2. Clear active transfers (idle state)
      state.setActiveJobForTesting(null);
      expect(state.hasActiveTransfers, isFalse);

      await state.sweepOrphanStagingDirsIfNeeded();

      // Sweep should have been called with 1 hour (3,600,000 ms)
      final sweepCalls = safCalls.where((c) => c.method == 'sweepOrphanStagingDirs').toList();
      expect(sweepCalls.length, equals(1));
      expect(sweepCalls.first.arguments['maxAgeMillis'], equals(3600000));
    });
  });
}
