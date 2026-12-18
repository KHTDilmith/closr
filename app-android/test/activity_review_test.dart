import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

import 'package:app_android/models/activity_review.dart';
import 'package:app_android/models/history_item.dart';
import 'package:app_android/widgets/activity_tools.dart';

void main() {
  final now = DateTime(2026, 1, 2);
  final rows = [
    BesideHistoryItem(
      id: '1',
      type: HistoryType.file,
      isOutgoing: true,
      peerName: 'Alex',
      peerFingerprint: 'secret',
      title: 'Private.pdf',
      timestamp: now,
      failedCount: 1,
      recipientNames: ['Sam', 'Eve'],
      totalBytes: 104857600,
    ),
  ];
  test('Search, thresholds and partial failures', () {
    for (final v in ActivityView.values) {
      expect(
        review(rows, 'PRIVATE eve', v, now).length,
        v == ActivityView.received ? 0 : 1,
      );
    }
    expect(review(rows, '', ActivityView.today, DateTime(2026, 1, 3)), isEmpty);
    expect(review(rows, 'secret', ActivityView.all, now), isEmpty);
  });
  test('Report includes only aggregate fields', () {
    expect(
      teamReport(rows),
      'direction,type,entries,needs_attention,recorded_bytes,failed_recipients\r\nsent,file,1,1,104857600,1',
    );
  });
  testWidgets('Team review previews scoped totals', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActivityTools(
            search: controller,
            view: ActivityView.all,
            onFilter: (_) {},
            onSearch: () {},
            rows: rows,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Team review'));
    await tester.pumpAndSettle();
    expect(find.text('Copy CSV'), findsOneWidget);
    expect(find.textContaining('Alex'), findsNothing);
  });
}
