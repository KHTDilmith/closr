import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../platform/platform_service.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../update/update_service.dart';
import '../version.dart';

/// Secure Markdown renderer for release notes:
/// - Truncates bodies above 100 KB and strips raw HTML/scripts via [UpdateSecurityValidator.sanitizeReleaseNotesMarkdown].
/// - Disables remote image auto-fetching (converts `![alt](url)` to a safe `[Image]` badge).
/// - Allows only `https://` links: allow-listed hosts (`github.com`, `github.io`, official Beside site)
///   open directly in the external browser; non-allow-listed HTTPS hosts require explicit user confirmation.
class SafeReleaseNotesMarkdown extends StatelessWidget {
  final String markdown;
  final Future<bool> Function(String url)? onOpenUrlOverride;

  const SafeReleaseNotesMarkdown({
    super.key,
    required this.markdown,
    this.onOpenUrlOverride,
  });

  Future<void> _handleLinkTap(
    BuildContext context,
    String text,
    String? href,
    String title,
  ) async {
    if (href == null || href.trim().isEmpty) return;
    final validation = UpdateSecurityValidator.classifyMarkdownLink(href);

    if (!validation.isHttps) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Blocked non-HTTPS link in release notes.'),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    final openFn = onOpenUrlOverride ?? PlatformService.openUrl;

    if (validation.isAllowListedHost) {
      await openFn(validation.normalizedUrl);
      return;
    }

    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('confirm_external_link_dialog'),
        title: const Text('Open external link?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This link points to an external website outside GitHub and Closr:',
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                validation.normalizedUrl,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('markdown_external_link_cancel'),
            onPressed: () => safePopRoute(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('markdown_external_link_confirm'),
            onPressed: () => safePopRoute(ctx, true),
            child: const Text('Open in Browser'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await openFn(validation.normalizedUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final safeMarkdown =
        UpdateSecurityValidator.sanitizeReleaseNotesMarkdown(markdown);
    final theme = Theme.of(context);

    return MarkdownBody(
      data: safeMarkdown,
      selectable: false,
      onTapLink: (text, href, title) =>
          _handleLinkTap(context, text, href, title),
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: BesideColors.textPrimary,
        ),
        h1: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: BesideColors.textPrimary,
        ),
        h2: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: BesideColors.textPrimary,
        ),
        h3: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          color: BesideColors.textPrimary,
        ),
        code: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12.5,
          backgroundColor: BesideColors.surfaceRaised,
          color: BesideColors.textPrimary,
        ),
        a: TextStyle(
          color: theme.colorScheme.primary,
          decoration: TextDecoration.underline,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Shows the "What's new / Release notes" modal sheet or dialog.
Future<void> showReleaseNotesSheet(
  BuildContext context,
  BesideState state,
) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => ReleaseNotesDialog(state: state),
  );
}

class ReleaseNotesDialog extends StatefulWidget {
  final BesideState state;

  const ReleaseNotesDialog({
    super.key,
    required this.state,
  });

  @override
  State<ReleaseNotesDialog> createState() => _ReleaseNotesDialogState();
}

class _ReleaseNotesDialogState extends State<ReleaseNotesDialog> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final latest = widget.state.latestReleaseInfo;
    final isChecking = widget.state.isCheckingForUpdates;
    final theme = Theme.of(context);

    return Dialog(
      key: const Key('release_notes_dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.new_releases_outlined, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      "What's New & Release Notes",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => safePopRoute(context),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      'Installed: v${BesideVersion.version}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (latest != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        'Latest fetched: v${latest.version} (${latest.formattedDate})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (latest != null) ...[
                        Text(
                          '${latest.title} (v${latest.version})',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Published ${latest.formattedDate}${latest.isPrerelease ? ' · Pre-release' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SafeReleaseNotesMarkdown(markdown: latest.bodyMarkdown),
                        if (latest.version != BesideVersion.version) ...[
                          const Divider(height: 28),
                          const Text(
                            'Currently Installed Version',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const SafeReleaseNotesMarkdown(
                            markdown: kBuiltInCurrentReleaseNotes,
                          ),
                        ],
                      ] else ...[
                        const SafeReleaseNotesMarkdown(
                          markdown: kBuiltInCurrentReleaseNotes,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const Divider(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (!widget.state.isStoreDistribution)
                    TextButton.icon(
                      onPressed: isChecking
                          ? null
                          : () => widget.state.checkForUpdatesNow(),
                      icon: isChecking
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh, size: 16),
                      label: Text(
                        isChecking ? 'Checking...' : 'Refresh from GitHub',
                      ),
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          final url = latest?.htmlUrl ??
                              '${BesideVersion.githubRepoUrl}/releases';
                          PlatformService.openUrl(url);
                        },
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('View on GitHub'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => safePopRoute(context),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
