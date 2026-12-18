import 'history_item.dart';

enum ActivityView {
  all('All activity'),
  sent('Sent'),
  received('Received'),
  today('Today'),
  large('100 MiB or more'),
  exceptions('Needs attention'),
  group('Group transfers');

  final String label;
  const ActivityView(this.label);
}

bool needsAttention(BesideHistoryItem row) =>
    !row.isSuccess || row.failedCount > 0;

List<BesideHistoryItem> review(
  Iterable<BesideHistoryItem> rows,
  String query,
  ActivityView view,
  DateTime now,
) {
  final words = query.trim().toLowerCase().split(RegExp(r'\s+'));
  return rows.where((row) {
    final date = row.timestamp.toLocal();
    final include = switch (view) {
      ActivityView.all => true,
      ActivityView.sent => row.isOutgoing,
      ActivityView.received => !row.isOutgoing,
      ActivityView.today =>
        date.year == now.year && date.month == now.month && date.day == now.day,
      ActivityView.large => row.totalBytes >= 100 * 1024 * 1024,
      ActivityView.exceptions => needsAttention(row),
      ActivityView.group => row.isMultiPeer,
    };
    if (!include || words.first.isEmpty) return include;
    final fields = [
      row.peerName,
      row.title,
      ...row.recipientNames,
      ...row.fileList,
    ].join(' ').toLowerCase();
    return words.every(fields.contains);
  }).toList();
}

// Only fixed labels and counts cross the clipboard boundary.
String teamReport(List<BesideHistoryItem> rows) {
  final out = [
    'direction,type,entries,needs_attention,recorded_bytes,failed_recipients',
  ];
  for (final sent in [true, false]) {
    for (final type in HistoryType.values) {
      final group = rows
          .where((r) => r.isOutgoing == sent && r.type == type)
          .toList();
      if (group.isEmpty) continue;
      out.add(
        [
          sent ? 'sent' : 'received',
          type.name,
          group.length,
          group.where(needsAttention).length,
          group.fold<int>(0, (n, r) => n + r.totalBytes),
          group.fold<int>(0, (n, r) => n + r.failedCount),
        ].join(','),
      );
    }
  }
  return out.join('\r\n');
}
