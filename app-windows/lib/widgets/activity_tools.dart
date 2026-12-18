import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/activity_review.dart';
import '../models/history_item.dart';

class ActivityTools extends StatelessWidget {
  final TextEditingController search;
  final ActivityView view;
  final ValueChanged<ActivityView> onFilter;
  final VoidCallback onSearch;
  final List<BesideHistoryItem> rows;
  const ActivityTools({
    super.key,
    required this.search,
    required this.view,
    required this.onFilter,
    required this.onSearch,
    required this.rows,
  });

  Future<void> _report(BuildContext context) async {
    final csv = teamReport(rows);
    final copy = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Team review'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${rows.length} matches across all tabs · ${rows.where(needsAttention).length} need attention',
            ),
            const SizedBox(height: 12),
            const Text(
              'Local history only. CSV totals exclude names, filenames, paths and message content.',
            ),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                csv,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: rows.isEmpty ? null : () => Navigator.pop(ctx, true),
            child: const Text('Copy CSV'),
          ),
        ],
      ),
    );
    if (copy != true) return;
    var message = 'Report copied';
    try {
      await Clipboard.setData(ClipboardData(text: csv));
    } catch (_) {
      message = 'Clipboard unavailable. Select the report to copy it manually.';
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: search,
            onChanged: (_) => onSearch(),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              hintText: 'Search activity',
              labelText: view == ActivityView.all ? null : view.label,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              suffixIcon: search.text.isEmpty && view == ActivityView.all
                  ? null
                  : IconButton(
                      tooltip: 'Reset search and filter',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        search.clear();
                        onFilter(ActivityView.all);
                      },
                    ),
            ),
          ),
        ),
        PopupMenuButton<ActivityView>(
          tooltip: 'Filter activity',
          initialValue: view,
          icon: Icon(view == ActivityView.all ? Icons.tune : Icons.filter_alt),
          onSelected: onFilter,
          itemBuilder: (_) => [
            for (final v in ActivityView.values)
              CheckedPopupMenuItem(
                value: v,
                checked: view == v,
                child: Text(v.label),
              ),
          ],
        ),
        IconButton(
          tooltip: 'Team review',
          onPressed: () => _report(context),
          icon: const Icon(Icons.summarize_outlined),
        ),
      ],
    ),
  );
}
