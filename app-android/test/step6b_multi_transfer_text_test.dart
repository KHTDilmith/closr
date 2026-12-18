import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/history_item.dart';
import 'package:app_android/screens/multi_peer_transfer_sheet.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  group('Step 6b Part A: Multi-Device Transfer Subtitle Verification (Android)', () {
    testWidgets('1. In Progress state displays live sharing speed and device count', (tester) async {
      final state = BesideState();
      final job1 = ActiveTransferJob(
        id: 'job-prog-1',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 1000000,
        status: TransferJobStatus.transferring,
        speedMbps: 3.5,
        sessionId: 'sess-prog',
      );
      final job2 = ActiveTransferJob(
        id: 'job-prog-2',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 1000000,
        status: TransferJobStatus.transferring,
        speedMbps: 2.5,
        sessionId: 'sess-prog',
      );
      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: state, sessionId: 'sess-prog'),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Sharing with 2 devices'), findsOneWidget);
      expect(find.textContaining('6.0 MB/s'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);
      expect(find.text('0/0 delivered'), findsNothing);
      state.dispose();
    });

    testWidgets('2. Done state displays real delivered count or All transfers completed, never 0 of 0', (tester) async {
      final state = BesideState();
      final job1 = ActiveTransferJob(
        id: 'job-done-1',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 2000000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-done',
      );
      final job2 = ActiveTransferJob(
        id: 'job-done-2',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 2000000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-done',
      );
      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: state, sessionId: 'sess-done'),
          ),
        ),
      );
      await tester.pump();

      // Displays exact completed count
      expect(find.text('2 of 2 delivered'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);
      expect(find.text('0/0 delivered'), findsNothing);

      // Now test with empty jobs list and history fallback
      state.dismissSession('sess-done');
      state.addHistoryItem(BesideHistoryItem(
        id: 'tx-done',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Device A, Device B',
        peerFingerprint: 'fp-a,fp-b',
        title: 'sample.zip',
        totalBytes: 4000000,
        isSuccess: true,
        timestamp: DateTime.now(),
        sessionId: 'sess-done',
        recipientNames: ['Device A', 'Device B'],
        deliveredCount: 2,
        failedCount: 0,
      ));
      await tester.pump();

      expect(find.text('2 of 2 delivered'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);

      // And test completely empty history / no jobs returns "All transfers completed"
      final emptyState = BesideState();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: emptyState, sessionId: 'sess-none'),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('All transfers completed'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);
      expect(find.text('0/0 delivered'), findsNothing);
      state.dispose();
      emptyState.dispose();
    });

    testWidgets('3. Partly Failed state displays exact delivered and failed breakdown', (tester) async {
      final state = BesideState();
      final job1 = ActiveTransferJob(
        id: 'job-part-1',
        direction: TransferDirection.sending,
        peerName: 'Device A',
        peerFingerprint: 'fp-a',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 2000000,
        status: TransferJobStatus.completed,
        speedMbps: 0.0,
        sessionId: 'sess-partial',
      );
      final job2 = ActiveTransferJob(
        id: 'job-part-2',
        direction: TransferDirection.sending,
        peerName: 'Device B',
        peerFingerprint: 'fp-b',
        title: 'sample.zip',
        totalBytes: 2000000,
        bytesTransferred: 0,
        status: TransferJobStatus.failed,
        speedMbps: 0.0,
        sessionId: 'sess-partial',
      );
      state.setActiveJobForTesting(job1);
      state.setActiveJobForTesting(job2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiPeerTransferSheet(state: state, sessionId: 'sess-partial'),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('1 of 2 delivered • 1 failed'), findsOneWidget);
      expect(find.text('0 of 0 delivered'), findsNothing);
      expect(find.text('0/0 delivered'), findsNothing);
      state.dispose();
    });
  });
}
