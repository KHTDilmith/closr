import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../platform/platform_service.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../update/update_service.dart';
import 'release_notes_sheet.dart';

/// Shows the "Update available" dialog for [release] (or [state.latestReleaseInfo] if omitted).
Future<void> showUpdateAvailableDialog(
  BuildContext context,
  BesideState state, [
  ReleaseInfo? release,
]) async {
  final targetRelease = release ?? state.latestReleaseInfo;
  if (targetRelease == null) return;
  state.consumeManualUpdatePrompt();
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => UpdateAvailableDialog(
      state: state,
      release: targetRelease,
    ),
  );
}

class UpdateAvailableDialog extends StatefulWidget {
  final BesideState state;
  final ReleaseInfo release;

  const UpdateAvailableDialog({
    super.key,
    required this.state,
    required this.release,
  });

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  bool _isDownloading = false;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _verifiedSavedPath;
  String? _downloadError;
  bool _androidBrowserOpened = false;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  String _formatSize(int bytes) {
    if (bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _downloadWindowsAsset(ReleaseAsset asset) async {
    if (_isDownloading) return;
    setState(() {
      _isDownloading = true;
      _receivedBytes = 0;
      _totalBytes = asset.sizeBytes;
      _verifiedSavedPath = null;
      _downloadError = null;
    });

    try {
      final savedPath = await widget.state.downloadAndVerifyUpdateAsset(
        release: widget.release,
        asset: asset,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total > 0 ? total : asset.sizeBytes;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _verifiedSavedPath = savedPath;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadError = e.toString();
      });
    }
  }

  Future<void> _openAndroidApkInBrowser(ReleaseAsset asset) async {
    if (!UpdateSecurityValidator.isAllowedGithubDownloadUrl(
      asset.browserDownloadUrl,
    )) {
      setState(() {
        _downloadError =
            'Download blocked: APK URL is not on an allow-listed GitHub HTTPS host.';
      });
      return;
    }
    setState(() {
      _downloadError = null;
      _androidBrowserOpened = true;
    });
    await PlatformService.openUrl(asset.browserDownloadUrl);
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final installerAsset = release.selectWindowsInstallerAsset();
    final zipAsset = release.selectWindowsPortableZipAsset();
    final apkAsset = release.selectAndroidApkAsset();
    final hasPlatformAsset = _isAndroid
        ? apkAsset != null
        : (installerAsset != null || zipAsset != null);

    final theme = Theme.of(context);

    final double? progressFraction =
        (_totalBytes > 0 && _receivedBytes >= 0)
            ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
            : null;

    return Dialog(
      key: const Key('update_available_dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 660),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: BesideColors.emerald.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      release.isPrerelease
                          ? 'PRE-RELEASE UPDATE'
                          : 'UPDATE AVAILABLE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: BesideColors.emerald,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    release.formattedDate,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                release.title,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                key: const Key('update_version_transition_badge'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'v${widget.state.currentAppVersion}  →  v${release.version}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: BesideColors.borderSubtle,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SafeReleaseNotesMarkdown(
                      markdown: release.bodyMarkdown,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Download progress indicator (Windows)
              if (_isDownloading) ...[
                LinearProgressIndicator(value: progressFraction),
                const SizedBox(height: 6),
                Text(
                  _totalBytes > 0
                      ? 'Downloading and verifying SHA-256 checksum... (${_formatSize(_receivedBytes)} / ${_formatSize(_totalBytes)})'
                      : 'Downloading and verifying SHA-256 checksum...',
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Error banner (checksum mismatch/missing or network error)
              if (_downloadError != null) ...[
                Container(
                  key: const Key('update_download_error_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BesideColors.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: BesideColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        color: BesideColors.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _downloadError!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: BesideColors.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Verified download banner (Windows)
              if (_verifiedSavedPath != null) ...[
                Container(
                  key: const Key('update_verified_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BesideColors.emerald.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: BesideColors.emerald.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.verified_outlined,
                            color: BesideColors.emerald,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'SHA-256 checksum verified! Ready to open.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: BesideColors.emerald,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _verifiedSavedPath!,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const Key('update_open_installer_button'),
                            onPressed: () {
                              PlatformService.openFile(_verifiedSavedPath!);
                            },
                            icon: const Icon(Icons.launch, size: 16),
                            label: const Text('Open installer'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('update_show_in_folder_button'),
                            onPressed: () {
                              PlatformService.revealFileInFolder(
                                _verifiedSavedPath!,
                              );
                            },
                            icon: const Icon(Icons.folder_open, size: 16),
                            label: const Text('Show in folder'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Android unknown-sources helper note
              if (_isAndroid && (apkAsset != null || _androidBrowserOpened)) ...[
                Container(
                  key: const Key('update_android_unknown_sources_help'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 16),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Android opens the signed APK download in your browser. When installing, Android may prompt you to allow "Install unknown apps" for your browser or Files app.',
                          style: TextStyle(fontSize: 12, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              if (!hasPlatformAsset) ...[
                Container(
                  key: const Key('update_no_platform_asset_notice'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'No installer asset for this platform was found on this release. You can view the release directly on GitHub.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Primary download buttons
              if (_verifiedSavedPath == null && hasPlatformAsset) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!_isAndroid && installerAsset != null)
                      FilledButton.icon(
                        key: const Key('update_download_installer_button'),
                        onPressed: _isDownloading
                            ? null
                            : () => _downloadWindowsAsset(installerAsset),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: Text(
                          installerAsset.sizeBytes > 0
                              ? 'Download Setup .exe (${_formatSize(installerAsset.sizeBytes)})'
                              : 'Download Setup .exe',
                        ),
                      ),
                    if (!_isAndroid && zipAsset != null)
                      OutlinedButton.icon(
                        key: const Key('update_download_zip_button'),
                        onPressed: _isDownloading
                            ? null
                            : () => _downloadWindowsAsset(zipAsset),
                        icon: const Icon(Icons.archive_outlined, size: 17),
                        label: Text(
                          zipAsset.sizeBytes > 0
                              ? 'Portable ZIP (${_formatSize(zipAsset.sizeBytes)})'
                              : 'Portable ZIP',
                        ),
                      ),
                    if (_isAndroid && apkAsset != null)
                      FilledButton.icon(
                        key: const Key('update_download_apk_button'),
                        onPressed: () => _openAndroidApkInBrowser(apkAsset),
                        icon: const Icon(Icons.open_in_browser, size: 17),
                        label: Text(
                          apkAsset.sizeBytes > 0
                              ? 'Download APK (${_formatSize(apkAsset.sizeBytes)})'
                              : 'Download APK',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              const Divider(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    key: const Key('update_view_github_button'),
                    onPressed: () => PlatformService.openUrl(release.htmlUrl),
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: const Text('View on GitHub'),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const Key('update_skip_version_button'),
                        onPressed: _isDownloading
                            ? null
                            : () async {
                                await widget.state.skipUpdateVersion(
                                  release.version,
                                );
                                if (context.mounted) {
                                  safePopRoute(context);
                                }
                              },
                        child: const Text('Skip this version'),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton(
                        key: const Key('update_remind_later_button'),
                        onPressed: _isDownloading
                            ? null
                            : () {
                                widget.state.dismissUpdatePromptForSession();
                                safePopRoute(context);
                              },
                        child: const Text('Remind me later'),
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
