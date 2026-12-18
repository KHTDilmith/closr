import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Step 1b: BesideState _activeJobs map & multi-job lifecycle', () {
    late BesideState state;
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('step1b_test_');
      state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path, saveDirectory: tempDir.path);
    });

    tearDown(() async {
      state.dispose();
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('Single _activeJobs map tracks multiple active jobs and exposes activeJob as derived getter', () {
      expect(state.activeJob, isNull);
      expect(state.activeJobs.isEmpty, isTrue);
      expect(state.hasActiveTransfers, isFalse);

      final job1 = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'Pixel 8',
        peerFingerprint: 'fp-pixel-8',
        title: 'photo.jpg',
        totalBytes: 5000,
        status: TransferJobStatus.queued,
      );

      final job2 = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'Galaxy Tab',
        peerFingerprint: 'fp-tab',
        title: 'doc.pdf',
        totalBytes: 12000,
        status: TransferJobStatus.connecting,
      );

      state.setActiveJobForTesting(job1);
      expect(state.activeJob?.id, equals('job-1'));
      expect(state.hasActiveTransfers, isTrue);

      state.setActiveJobForTesting(job2);
      // Both jobs in map
      expect(state.activeJobs.length, equals(2));
      expect(state.activeJobById('job-1')?.status, equals(TransferJobStatus.queued));
      expect(state.activeJobById('job-2')?.status, equals(TransferJobStatus.connecting));
      expect(state.activeJob?.id, equals('job-2'));

      // Dismiss job-2, activeJob derives job-1
      state.dismissActiveJob('job-2');
      expect(state.activeJobs.containsKey('job-2'), isFalse);
      expect(state.activeJob?.id, equals('job-1'));
      expect(state.hasActiveTransfers, isTrue);

      // Dismiss all
      state.dismissActiveJob();
      expect(state.activeJob, isNull);
      expect(state.activeJobs.isEmpty, isTrue);
      expect(state.hasActiveTransfers, isFalse);
    });

    test('activeJob getter prefers the most recent active job and falls back to latest job', () {
      final job1 = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'Pixel 8',
        peerFingerprint: 'fp-pixel-8',
        title: 'photo.jpg',
        totalBytes: 5000,
        status: TransferJobStatus.completed, // finished
      );

      final job2 = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'Galaxy Tab',
        peerFingerprint: 'fp-tab',
        title: 'doc.pdf',
        totalBytes: 12000,
        status: TransferJobStatus.transferring, // active
      );

      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      // Job 1 is finished, Job 2 is active -> activeJob must return job2
      expect(state.activeJob?.id, equals('job-2'));

      // Add Job 3 which is already finished
      final job3 = ActiveTransferJob(
        id: 'job-3',
        direction: TransferDirection.sending,
        peerName: 'Desktop PC',
        peerFingerprint: 'fp-pc',
        title: 'notes.txt',
        totalBytes: 500,
        status: TransferJobStatus.completed, // finished
      );
      state.setActiveJobForTesting(job3);

      // Job 2 is still active, so activeJob still returns job2
      expect(state.activeJob?.id, equals('job-2'));

      // When job 2 completes as well, activeJob falls back to latest job in map (job3)
      final job2Finished = ActiveTransferJob(
        id: 'job-2',
        direction: TransferDirection.sending,
        peerName: 'Galaxy Tab',
        peerFingerprint: 'fp-tab',
        title: 'doc.pdf',
        totalBytes: 12000,
        status: TransferJobStatus.completed,
      );
      state.setActiveJobForTesting(job2Finished);
      expect(state.activeJob?.id, equals('job-3'));
    });

    test('cancelActiveTransfer removes single-peer jobs but keeps multi-peer jobs as cancelled', () async {
      // 1. Single-peer job (sessionId == null)
      final singleJob = ActiveTransferJob(
        id: 'single-job-1',
        direction: TransferDirection.sending,
        peerName: 'Device Single',
        peerFingerprint: 'fp-single',
        title: 'single.txt',
        totalBytes: 500,
        status: TransferJobStatus.transferring,
      );

      // 2. Multi-peer jobs (sessionId != null)
      final multiJobA = ActiveTransferJob(
        id: 'multi-job-a',
        sessionId: 'sess-123',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        title: 'multi.txt',
        totalBytes: 1000,
        status: TransferJobStatus.transferring,
      );
      final multiJobB = ActiveTransferJob(
        id: 'multi-job-b',
        sessionId: 'sess-123',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        title: 'multi.txt',
        totalBytes: 1000,
        status: TransferJobStatus.transferring,
      );

      state.setActiveJobForTesting(singleJob);
      state.setActiveJobForTesting(multiJobA);
      state.setActiveJobForTesting(multiJobB);
      expect(state.activeJobs.length, equals(3));

      // Cancelling single-peer job removes it immediately from _activeJobs
      await state.cancelActiveTransfer('single-job-1');
      expect(state.activeJobById('single-job-1'), isNull);
      expect(state.activeJobs.length, equals(2));

      // Cancelling multi-peer job keeps it with status=cancelled for session accounting
      await state.cancelActiveTransfer('multi-job-a');
      final cancelledJobA = state.activeJobById('multi-job-a');
      expect(cancelledJobA, isNotNull);
      expect(cancelledJobA?.status, equals(TransferJobStatus.cancelled));
      expect(cancelledJobA?.error, equals('Transfer cancelled by user'));

      // Sibling job B is completely unaffected and remains transferring
      expect(state.activeJobById('multi-job-b')?.status, equals(TransferJobStatus.transferring));
      expect(state.activeJob?.id, equals('multi-job-b'));
    });

    test('ActiveTransferJob.isProRequired detects BESIDE_PRO_REQUIRED consistently', () {
      final freeLimitJob = ActiveTransferJob(
        id: 'pro-job-1',
        direction: TransferDirection.sending,
        peerName: 'Peer 2',
        peerFingerprint: 'fp-2',
        title: 'batch.zip',
        totalBytes: 5000,
        status: TransferJobStatus.failed,
        error: 'BESIDE_PRO_REQUIRED: Beside Free supports sending to 1 device at a time.',
      );
      expect(freeLimitJob.isProRequired, isTrue);

      final networkErrorJob = ActiveTransferJob(
        id: 'net-job-1',
        direction: TransferDirection.sending,
        peerName: 'Peer 1',
        peerFingerprint: 'fp-1',
        title: 'doc.pdf',
        totalBytes: 100,
        status: TransferJobStatus.failed,
        error: 'Connection reset by peer',
      );
      expect(networkErrorJob.isProRequired, isFalse);
    });

    test('startMultiPeerSendJob covers queued -> connecting -> transferring -> completed per peer', () async {
      final peerA = const rust_api.DiscoveredPeerCard(
        instanceName: 'Peer A',
        deviceName: 'Peer A',
        fingerprint: 'fp-a',
        addresses: ['192.168.1.10'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'phone',
        endpoints: ['192.168.1.10:52520'],
      );
      final peerB = const rust_api.DiscoveredPeerCard(
        instanceName: 'Peer B',
        deviceName: 'Peer B',
        fingerprint: 'fp-b',
        addresses: ['192.168.1.11'],
        port: 52520,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'tablet',
        endpoints: ['192.168.1.11:52520'],
      );

      final fileA = File('${tempDir.path}/test_send.txt');
      await fileA.writeAsString('step1b content');

      final items = [
        rust_api.AppBatchSendItem(localPath: fileA.path, relpath: 'test_send.txt'),
      ];

      final eventController = StreamController<rust_api.AppMultiPeerProgressEvent>.broadcast();

      final sessId = await state.startMultiPeerSendJob(
        peers: [peerA, peerB],
        items: items,
        totalBytes: 14,
        testStreamOverride: eventController.stream,
      );

      expect(sessId, startsWith('mpsess-'));
      expect(state.activeJobs.length, equals(2));

      // Initial state is queued for both peers
      final jobA = state.activeJobsList.firstWhere((j) => j.peerFingerprint == 'fp-a');
      final jobB = state.activeJobsList.firstWhere((j) => j.peerFingerprint == 'fp-b');
      expect(jobA.status, equals(TransferJobStatus.queued));
      expect(jobB.status, equals(TransferJobStatus.queued));

      // Emit connecting for Peer A
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.connecting,
        sessionId: sessId,
        transferId: jobA.id,
        peerFingerprint: 'fp-a',
        peerName: 'Peer A',
        peerAddr: '192.168.1.10:52520',
        bytesTransferred: BigInt.zero,
        totalBytes: BigInt.from(14),
        speedMbps: 0.0,
        totalFiles: 1,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(state.activeJobById(jobA.id)?.status, equals(TransferJobStatus.connecting));

      // Emit transferring for Peer A
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.transferring,
        sessionId: sessId,
        transferId: jobA.id,
        peerFingerprint: 'fp-a',
        peerName: 'Peer A',
        peerAddr: '192.168.1.10:52520',
        bytesTransferred: BigInt.from(7),
        totalBytes: BigInt.from(14),
        speedMbps: 12.5,
        totalFiles: 1,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(state.activeJobById(jobA.id)?.status, equals(TransferJobStatus.transferring));
      expect(state.activeJobById(jobA.id)?.bytesTransferred, equals(7));

      // Emit completed (success) for Peer A
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.success,
        sessionId: sessId,
        transferId: jobA.id,
        peerFingerprint: 'fp-a',
        peerName: 'Peer A',
        peerAddr: '192.168.1.10:52520',
        bytesTransferred: BigInt.from(14),
        totalBytes: BigInt.from(14),
        speedMbps: 15.0,
        totalFiles: 1,
      ));

      // Emit decline for Peer B
      eventController.add(rust_api.AppMultiPeerProgressEvent(
        eventType: rust_api.AppMultiPeerEventType.declined,
        sessionId: sessId,
        transferId: jobB.id,
        peerFingerprint: 'fp-b',
        peerName: 'Peer B',
        peerAddr: '192.168.1.11:52520',
        bytesTransferred: BigInt.zero,
        totalBytes: BigInt.from(14),
        speedMbps: 0.0,
        totalFiles: 1,
        error: 'DECLINED_BY_PEER',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(state.activeJobById(jobA.id)?.status, equals(TransferJobStatus.completed));
      expect(state.activeJobById(jobB.id)?.status, equals(TransferJobStatus.declined));
      expect(state.activeJobById(jobB.id)?.message, contains('Transfer declined'));

      await eventController.close();
    });

    test('retryFailedSendJob re-snapshots items, detects file modification, and warns', () async {
      final file = File('${tempDir.path}/retry_test.txt');
      await file.writeAsString('version 1');

      final initialItems = [
        rust_api.AppBatchSendItem(localPath: file.path, relpath: 'retry_test.txt'),
      ];

      final failedJob = ActiveTransferJob(
        id: 'failed-job-1',
        direction: TransferDirection.sending,
        peerName: 'Receiver Device',
        peerFingerprint: 'fp-recv',
        peerAddr: '127.0.0.1:52520',
        title: 'retry_test.txt',
        totalBytes: 9,
        status: TransferJobStatus.failed,
        batchItems: initialItems,
        snapshottedItems: [
          rust_api.AppSnapshottedBatchItem(
            localPath: file.path,
            relpath: 'retry_test.txt',
            size: BigInt.from(9),
            mtime: BigInt.from(file.statSync().modified.millisecondsSinceEpoch ~/ 1000),
          ),
        ],
      );

      state.setActiveJobForTesting(failedJob);

      // Modify the file on disk before retrying
      await file.writeAsString('version 2 modified longer content');
      final newLen = file.lengthSync();

      final retryStreamController = StreamController<rust_api.BatchProgressEvent>.broadcast();

      final warning = await state.retryFailedSendJob(
        'failed-job-1',
        testStreamOverride: retryStreamController.stream,
      );

      expect(warning, isNotNull);
      expect(warning, contains('file(s) changed since the first attempt'));
      expect(warning, contains('retry_test.txt'));

      final retriedJob = state.activeJobById('failed-job-1')!;
      expect(retriedJob.modifiedFilesWarning, contains('retry_test.txt'));
      expect(retriedJob.totalBytes, equals(newLen));
      expect(retriedJob.status, equals(TransferJobStatus.connecting));

      await retryStreamController.close();
    });
  });
}
