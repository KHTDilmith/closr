import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/beside_state.dart';
import '../src/rust/api/app_api.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'pairing_sheet.dart';
import 'send_sheet.dart';
import 'receive_dialog.dart';
import 'receive_message_dialog.dart';
import 'trusted_devices_sheet.dart';
import 'settings_sheet.dart';
import 'history_sheet.dart';
import 'chat_screen.dart';
import 'group_chat_screen.dart';
import 'conversations_screen.dart';
import 'pro_upgrade_sheet.dart';
import 'multi_peer_transfer_sheet.dart';
import 'update_dialog.dart';
import '../widgets/closr_logo.dart';
import '../platform/platform_service.dart';
import '../models/device_filters.dart';
import '../models/device_group.dart';
import 'dart:io';
import '../version.dart';

class HomeScreen extends StatefulWidget {
  final BesideState state;

  const HomeScreen({super.key, required this.state});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _showingIncomingPairing = false;
  bool _showingIncomingTransfer = false;
  bool _showingIncomingMessage = false;
  bool _showingStartupConsent = false;
  bool _showingUpdateDialog = false;
  bool _isWindowHiddenInTray = false;
  Timer? _pairingWindowTimer;
  Timer? _quickSendDebounceTimer;
  final List<String> _pendingQuickSendArgs = [];
  int _pairingWindowRemaining = 0;
  bool _isMultiSelectMode = false;
  int _mobileNavIndex = 0;

  final TextEditingController _deviceSearchController = TextEditingController();
  final FocusNode _deviceSearchFocusNode = FocusNode();
  String _deviceSearchQuery = '';
  DeviceTypeFilter _selectedTypeFilter = DeviceTypeFilter.all;
  DeviceStatusFilter _selectedStatusFilter = DeviceStatusFilter.nearby;

  int _feedbackSelectedRating = 0;
  bool _feedbackIsSubmitting = false;
  bool _feedbackSubmittedLocally = false;
  bool _feedbackShowQuoteInput = false;
  final TextEditingController _feedbackCommentController = TextEditingController();
  final TextEditingController _feedbackAuthorController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _deviceSearchFocusNode.addListener(() {
      if (mounted) setState(() {});
    });
    widget.state.addListener(_onStateChanged);
    PlatformService.requestNotificationPermission();
    PlatformService.initializeWindowChannel(
      onTrayAction: _handleTrayAction,
      onExternalCommandLineArgs: _enqueueExternalQuickSendArgs,
      onToastAction: (payload) {
        final action = payload['action'] ?? '';
        if (action == 'open_app' || action == 'view_text') {
          _isWindowHiddenInTray = false;
        }
        widget.state.handleToastAction(payload);
      },
      onExternalSharePayload: (payload) {
        unawaited(_handleExternalSharePayload(payload));
      },
    );
    PlatformService.isWindowVisible().then((visible) {
      if (!mounted) return;
      if (_isWindowHiddenInTray != !visible) {
        _isWindowHiddenInTray = !visible;
        if (visible) {
          _onStateChanged();
        }
      }
    });
    PlatformService.getInitialCommandLineArgs().then((args) {
      if (!mounted || args.isEmpty) return;
      _enqueueExternalQuickSendArgs(args);
    });
    PlatformService.getInitialSharedPayload().then((payload) {
      if (!mounted || payload == null) return;
      unawaited(_handleExternalSharePayload(payload));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowStartupConsentDialog();
    });
  }

  void _enqueueExternalQuickSendArgs(List<String> args) {
    if (!mounted || args.isEmpty) return;
    _isWindowHiddenInTray = false;
    for (final arg in args) {
      final trimmed = arg.trim();
      if (trimmed.isNotEmpty &&
          trimmed != '--minimized' &&
          trimmed != '--show' &&
          trimmed != '--toast-activated' &&
          trimmed != '-Embedding') {
        _pendingQuickSendArgs.add(trimmed);
      }
    }
    if (_pendingQuickSendArgs.isEmpty) return;
    _quickSendDebounceTimer?.cancel();
    _quickSendDebounceTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || _pendingQuickSendArgs.isEmpty) return;
      final batch = List<String>.from(_pendingQuickSendArgs);
      _pendingQuickSendArgs.clear();
      unawaited(_processQuickSendPaths(batch));
    });
  }

  Future<void> _processQuickSendPaths(
    List<String> rawPaths, {
    bool skipColdStartWait = false,
  }) async {
    if (!mounted || rawPaths.isEmpty) return;
    _isWindowHiddenInTray = false;
    await PlatformService.showWindow();
    if (!mounted) return;

    final resolution = PlatformService.resolvePathsForQuickSend(rawPaths);

    if (resolution.items.isEmpty) {
      if (resolution.containsDirectory && resolution.missingPaths.isEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('quick_send_empty_folder_dialog'),
            backgroundColor: BesideColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: BesideColors.border, width: 1.5),
            ),
            title: Text(
              'Empty Folder',
              style: TextStyle(
                color: BesideColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            content: Text(
              'The selected folder contains no files to send.',
              style: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
            ),
            actions: [
              FilledButton(
                onPressed: () => safePopRoute(ctx),
                style: FilledButton.styleFrom(
                  backgroundColor: BesideColors.teal,
                  foregroundColor: Colors.white,
                ),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      } else if (resolution.missingPaths.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('quick_send_missing_path_dialog'),
            backgroundColor: BesideColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: BesideColors.border, width: 1.5),
            ),
            title: Text(
              'File or Folder Not Found',
              style: TextStyle(
                color: BesideColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            content: Text(
              'Could not find or read the selected path:\n${resolution.missingPaths.first}',
              style: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
            ),
            actions: [
              FilledButton(
                onPressed: () => safePopRoute(ctx),
                style: FilledButton.styleFrom(
                  backgroundColor: BesideColors.teal,
                  foregroundColor: Colors.white,
                ),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    }

    // Enforce existing Beside Free / Pro limits (same rules as in-app flow)
    if (!widget.state.isPro) {
      final hasFolderStructure = resolution.containsDirectory ||
          resolution.items.any((i) => i.fromDirectory || i.relpath.contains('/'));
      if (hasFolderStructure) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Recursive folder transfers require Closr Pro. Closr Free supports single files up to 1 MB.',
        );
        return;
      }
      if (resolution.items.length > BesideState.freeMaxFilesPerTransfer) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free supports sending 1 file at a time (up to 1 MB). Unlock Closr Pro for multi-file batches.',
        );
        return;
      }
      for (final item in resolution.items) {
        if (item.sizeBytes > BesideState.freeMaxFileSizeBytes) {
          await showProUpgradeSheet(
            context,
            widget.state,
            reason:
                'File "${item.relpath}" exceeds the 1 MB Closr Free limit.',
          );
          return;
        }
      }
    }

    final queueItems = resolution.items
        .map((i) => QueueItem(
              localPath: i.localPath,
              relpath: i.relpath,
              size: i.sizeBytes,
            ))
        .toList();

    // Wait briefly on cold start if trusted devices exist and mDNS discovery is warming up
    if (!skipColdStartWait &&
        widget.state.isDiscovering &&
        widget.state.onlinePairedPeers.isEmpty &&
        widget.state.trustedPeers.isNotEmpty) {
      for (int i = 0; i < 8; i++) {
        await Future.delayed(const Duration(milliseconds: 200));
        if (!mounted) return;
        if (widget.state.onlinePairedPeers.isNotEmpty) break;
      }
    }

    final pairedOnline = widget.state.onlinePairedPeers;
    if (pairedOnline.isEmpty) {
      await _showNoOnlinePairedDeviceDialog(queueItems, resolution.totalBytes);
      return;
    }

    if (pairedOnline.length == 1 && widget.state.deviceGroups.isEmpty) {
      // Skip device picker when exactly one paired device is online and no groups exist
      await SendSheet.show(
        context,
        widget.state,
        pairedOnline.first,
        initialItems: queueItems,
        autoStartSend: true,
      );
      return;
    }

    final itemSummary = queueItems.length == 1
        ? queueItems.first.relpath
        : '${queueItems.length} files';
    _showPeerPickerModal(
      context: context,
      modalKey: const Key('quick_send_device_picker'),
      title: 'Send with Closr',
      subtitle:
          '$itemSummary (${BesideState.formatByteSize(resolution.totalBytes)}) • Choose recipient(s) or group',
      headerIcon: resolution.containsDirectory
          ? Icons.folder_open_rounded
          : Icons.file_upload_outlined,
      peers: pairedOnline,
      actionLabel: 'Send',
      actionIcon: Icons.arrow_forward_rounded,
      onSelect: (peer) {
        SendSheet.show(
          context,
          widget.state,
          peer,
          initialItems: queueItems,
          autoStartSend: true,
        );
      },
      onMultiSelect: (selected) async {
        if (selected.length > 1 && !widget.state.isPro) {
          await showProUpgradeSheet(context, widget.state);
          return;
        }
        final sessId = await widget.state.startMultiPeerSendJob(
          peers: selected,
          items: queueItems.map((i) => AppBatchSendItem(localPath: i.localPath, relpath: i.relpath)).toList(),
          totalBytes: resolution.totalBytes,
        );
        if (mounted) {
          MultiPeerTransferSheet.show(context, widget.state, sessionId: sessId);
        }
      },
    );
  }

  Future<void> _handleExternalSharePayload(
    SharedPayload payload, {
    bool skipColdStartWait = false,
  }) async {
    if (!mounted) return;

    if (payload.isRejected) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('share_rejected_dialog'),
          backgroundColor: BesideColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: BesideColors.border, width: 1.5),
          ),
          title: Text(
            'Cannot Share Item',
            style: TextStyle(
              color: BesideColors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          content: Text(
            payload.error ??
                'The shared item could not be accessed or used an unsupported internal URI.',
            style: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
          ),
          actions: [
            FilledButton(
              onPressed: () => safePopRoute(ctx),
              style: FilledButton.styleFrom(
                backgroundColor: BesideColors.teal,
                foregroundColor: Colors.white,
              ),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    if (payload.isText) {
      final text = payload.text!.trim();
      if (text.isEmpty) return;

      if (!widget.state.isPro &&
          text.runes.length > BesideState.freeMaxTextChars) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free limits outgoing text messages to ${BesideState.freeMaxTextChars} characters (yours is ${text.runes.length}). Unlock Closr Pro for unlimited text & code snippets.',
        );
        return;
      }

      if (!skipColdStartWait &&
          widget.state.isDiscovering &&
          widget.state.onlinePairedPeers.isEmpty &&
          widget.state.trustedPeers.isNotEmpty) {
        for (int i = 0; i < 8; i++) {
          await Future.delayed(const Duration(milliseconds: 200));
          if (!mounted) return;
          if (widget.state.onlinePairedPeers.isNotEmpty) break;
        }
      }

      final pairedOnline = widget.state.onlinePairedPeers;
      if (pairedOnline.isEmpty) {
        await _showNoOnlinePairedDeviceDialog(
          const [],
          0,
          sharedText: text,
        );
        return;
      }

      if (pairedOnline.length == 1) {
        final peer = pairedOnline.first;
        final addr = peer.addresses.isNotEmpty
            ? '${peer.addresses.first}:${peer.port}'
            : '127.0.0.1:${peer.port}';
        await widget.state.sendTextMessage(
          peerAddr: addr,
          peer: peer,
          text: text,
        );
        return;
      }

      _showPeerPickerModal(
        context: context,
        modalKey: const Key('quick_send_device_picker'),
        title: 'Share with Closr',
        subtitle:
            'Text message (${text.runes.length} chars) • Choose a paired device',
        headerIcon: Icons.chat_bubble_outline_rounded,
        peers: pairedOnline,
        actionLabel: 'Send',
        actionIcon: Icons.arrow_forward_rounded,
        onSelect: (peer) {
          final addr = peer.addresses.isNotEmpty
              ? '${peer.addresses.first}:${peer.port}'
              : '127.0.0.1:${peer.port}';
          unawaited(widget.state.sendTextMessage(
            peerAddr: addr,
            peer: peer,
            text: text,
          ));
        },
      );
      return;
    }

    if (payload.isFiles) {
      if (!widget.state.isPro) {
        if (payload.files.length > BesideState.freeMaxFilesPerTransfer) {
          await PlatformService.cleanupShareStaging(
            stagingDir: payload.stagingDir,
          );
          if (!mounted) return;
          await showProUpgradeSheet(
            context,
            widget.state,
            reason:
                'Closr Free supports sending 1 file at a time (up to 1 MB). Unlock Closr Pro for multi-file batches.',
          );
          return;
        }
        for (final item in payload.files) {
          if (item.sizeBytes > BesideState.freeMaxFileSizeBytes) {
            await PlatformService.cleanupShareStaging(
              stagingDir: payload.stagingDir,
            );
            if (!mounted) return;
            await showProUpgradeSheet(
              context,
              widget.state,
              reason:
                  'File "${item.relpath}" exceeds the 1 MB Closr Free limit.',
            );
            return;
          }
        }
      }

      final queueItems = payload.files
          .map((i) => QueueItem(
                localPath: i.localPath,
                relpath: i.relpath,
                size: i.sizeBytes,
              ))
          .toList();

      if (!skipColdStartWait &&
          widget.state.isDiscovering &&
          widget.state.onlinePairedPeers.isEmpty &&
          widget.state.trustedPeers.isNotEmpty) {
        for (int i = 0; i < 8; i++) {
          await Future.delayed(const Duration(milliseconds: 200));
          if (!mounted) return;
          if (widget.state.onlinePairedPeers.isNotEmpty) break;
        }
      }

      final pairedOnline = widget.state.onlinePairedPeers;
      if (pairedOnline.isEmpty) {
        await _showNoOnlinePairedDeviceDialog(
          queueItems,
          payload.totalBytes,
          shareStagingDir: payload.stagingDir,
        );
        return;
      }

      if (pairedOnline.length == 1 && widget.state.deviceGroups.isEmpty) {
        await SendSheet.show(
          context,
          widget.state,
          pairedOnline.first,
          initialItems: queueItems,
          autoStartSend: true,
          shareStagingDir: payload.stagingDir,
        );
        return;
      }

      final itemSummary = queueItems.length == 1
          ? queueItems.first.relpath
          : '${queueItems.length} files';
      _showPeerPickerModal(
        context: context,
        modalKey: const Key('quick_send_device_picker'),
        title: 'Share with Closr',
        subtitle:
            '$itemSummary (${BesideState.formatByteSize(payload.totalBytes)}) • Choose recipient(s) or group',
        headerIcon: Icons.file_upload_outlined,
        peers: pairedOnline,
        actionLabel: 'Send',
        actionIcon: Icons.arrow_forward_rounded,
        onSelect: (peer) {
          SendSheet.show(
            context,
            widget.state,
            peer,
            initialItems: queueItems,
            autoStartSend: true,
            shareStagingDir: payload.stagingDir,
          );
        },
        onMultiSelect: (selected) async {
          if (selected.length > 1 && !widget.state.isPro) {
            await showProUpgradeSheet(context, widget.state);
            return;
          }
          final sessId = await widget.state.startMultiPeerSendJob(
            peers: selected,
            items: queueItems.map((i) => AppBatchSendItem(localPath: i.localPath, relpath: i.relpath)).toList(),
            totalBytes: payload.totalBytes,
            shareStagingDir: payload.stagingDir,
          );
          if (mounted) {
            MultiPeerTransferSheet.show(context, widget.state, sessionId: sessId);
          }
        },
      );
    }
  }

  Future<void> _showNoOnlinePairedDeviceDialog(
    List<QueueItem> queueItems,
    int totalBytes, {
    String? sharedText,
    String? shareStagingDir,
  }) async {
    if (!mounted) return;
    final hasTrusted = widget.state.trustedPeers.isNotEmpty;
    final trustedNames =
        widget.state.trustedPeers.map((p) => p.deviceName).join(', ');

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('quick_send_no_device_dialog'),
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.border, width: 1.5),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: BesideColors.coralSubtle,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.wifi_off_rounded,
                color: BesideColors.coral,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                hasTrusted ? 'No Paired Device Online' : 'No Paired Devices',
                style: TextStyle(
                  color: BesideColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          hasTrusted
              ? 'None of your paired devices ($trustedNames) are currently online on this Wi-Fi network.\n\nMake sure Closr is open on the receiving device and connected to the same Wi-Fi.'
              : 'You have not paired any devices yet. Pair your phone, tablet, or PC in Closr first to use "Send with Closr".',
          style: TextStyle(
            color: BesideColors.textSecondary,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('quick_send_no_device_close_button'),
            onPressed: () {
              if (shareStagingDir != null) {
                PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
              }
              safePopRoute(ctx);
            },
            child: Text(
              'Close',
              style: TextStyle(color: BesideColors.textSecondary),
            ),
          ),
          if (hasTrusted)
            FilledButton.icon(
              key: const Key('quick_send_rescan_button'),
              onPressed: () async {
                if (!safePopRoute(ctx)) return;
                await widget.state.refreshDiscovery();
                await Future.delayed(const Duration(milliseconds: 500));
                if (!mounted) return;
                final online = widget.state.onlinePairedPeers;
                if (sharedText != null && sharedText.isNotEmpty) {
                  if (online.length == 1) {
                    final peer = online.first;
                    final addr = peer.addresses.isNotEmpty
                        ? '${peer.addresses.first}:${peer.port}'
                        : '127.0.0.1:${peer.port}';
                    await widget.state.sendTextMessage(
                      peerAddr: addr,
                      peer: peer,
                      text: sharedText,
                    );
                  } else if (online.length > 1) {
                    _showPeerPickerModal(
                      context: context,
                      modalKey: const Key('quick_send_device_picker'),
                      title: 'Share with Closr',
                      subtitle:
                          'Text message (${sharedText.runes.length} chars) • Choose a paired device',
                      headerIcon: Icons.chat_bubble_outline_rounded,
                      peers: online,
                      actionLabel: 'Send',
                      actionIcon: Icons.arrow_forward_rounded,
                      onSelect: (peer) {
                        final addr = peer.addresses.isNotEmpty
                            ? '${peer.addresses.first}:${peer.port}'
                            : '127.0.0.1:${peer.port}';
                        unawaited(widget.state.sendTextMessage(
                          peerAddr: addr,
                          peer: peer,
                          text: sharedText,
                        ));
                      },
                    );
                  } else {
                    await _showNoOnlinePairedDeviceDialog(
                      queueItems,
                      totalBytes,
                      sharedText: sharedText,
                      shareStagingDir: shareStagingDir,
                    );
                  }
                  return;
                }
                if (online.length == 1) {
                  await SendSheet.show(
                    context,
                    widget.state,
                    online.first,
                    initialItems: queueItems,
                    autoStartSend: true,
                    shareStagingDir: shareStagingDir,
                  );
                } else if (online.length > 1) {
                  final itemSummary = queueItems.length == 1
                      ? queueItems.first.relpath
                      : '${queueItems.length} files';
                  _showPeerPickerModal(
                    context: context,
                    modalKey: const Key('quick_send_device_picker'),
                    title: 'Send with Closr',
                    subtitle:
                        '$itemSummary (${BesideState.formatByteSize(totalBytes)}) • Choose a paired device',
                    headerIcon: Icons.file_upload_outlined,
                    peers: online,
                    actionLabel: 'Send',
                    actionIcon: Icons.arrow_forward_rounded,
                    onSelect: (peer) {
                      SendSheet.show(
                        context,
                        widget.state,
                        peer,
                        initialItems: queueItems,
                        autoStartSend: true,
                        shareStagingDir: shareStagingDir,
                      );
                    },
                    onMultiSelect: (selected) async {
                      if (selected.length > 1 && !widget.state.isPro) {
                        await showProUpgradeSheet(context, widget.state);
                        return;
                      }
                      final sessId = await widget.state.startMultiPeerSendJob(
                        peers: selected,
                        items: queueItems.map((i) => AppBatchSendItem(localPath: i.localPath, relpath: i.relpath)).toList(),
                        totalBytes: totalBytes,
                        shareStagingDir: shareStagingDir,
                      );
                      if (mounted) {
                        MultiPeerTransferSheet.show(context, widget.state, sessionId: sessId);
                      }
                    },
                  );
                } else {
                  await _showNoOnlinePairedDeviceDialog(
                    queueItems,
                    totalBytes,
                    shareStagingDir: shareStagingDir,
                  );
                }
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text(
                'Rescan Network',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: BesideColors.teal,
                foregroundColor: Colors.white,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _handleTrayAction(String action) async {
    if (!mounted) return;
    switch (action) {
      case 'open':
      case 'windowShown':
        _isWindowHiddenInTray = false;
        unawaited(widget.state.maybeRunAutomaticUpdateCheck());
        _onStateChanged();
        break;
      case 'updateAvailable':
        _isWindowHiddenInTray = false;
        await PlatformService.showWindow();
        if (mounted) {
          if (widget.state.latestReleaseInfo != null) {
            await showUpdateAvailableDialog(context, widget.state);
          } else {
            await widget.state.checkForUpdatesNow();
            if (mounted && widget.state.latestReleaseInfo != null) {
              await showUpdateAvailableDialog(context, widget.state);
            }
          }
        }
        break;
      case 'windowHiddenToTray':
        _isWindowHiddenInTray = true;
        if (!widget.state.trayHintShown) {
          await widget.state.markTrayHintShown();
          await PlatformService.showTrayBalloon(
            title: 'Closr is still running',
            body:
                'Closr stays in the system tray so you can receive files anytime. Right-click the tray icon to Quit.',
          );
        }
        break;
      case 'togglePauseReceiving':
        await widget.state.togglePauseReceiving();
        break;
      case 'toggleAutoAccept':
        if (!widget.state.isPro) {
          _isWindowHiddenInTray = false;
          await PlatformService.showWindow();
          if (mounted) {
            await showProUpgradeSheet(
              context,
              widget.state,
              reason:
                  'Auto-accepting transfers from paired devices requires Closr Pro.',
            );
          }
        } else {
          await widget.state.setAutoAcceptTrusted(!widget.state.autoAcceptTrusted);
        }
        break;
      case 'sendFiles':
        _isWindowHiddenInTray = false;
        await PlatformService.showWindow();
        if (mounted) {
          _onDropzoneSend(context, false);
        }
        break;
      case 'openSettings':
        _isWindowHiddenInTray = false;
        await PlatformService.showWindow();
        if (mounted) {
          await SettingsSheet.show(context, widget.state);
        }
        break;
      case 'quit':
        await widget.state.stopListener();
        await widget.state.stopDiscovery();
        await PlatformService.quitApplication();
        break;
    }
  }

  Future<void> _maybeShowStartupConsentDialog() async {
    if (!mounted ||
        _showingStartupConsent ||
        !widget.state.shouldPromptStartupConsent ||
        widget.state.deviceInfo == null) {
      return;
    }
    final visible = await PlatformService.isWindowVisible();
    if (!visible || !mounted || _showingStartupConsent || !widget.state.shouldPromptStartupConsent) {
      return;
    }
    _showingStartupConsent = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        key: const Key('startup_consent_dialog'),
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.border, width: 1.5),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: BesideColors.tealSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.power_settings_new_rounded,
                color: BesideColors.teal,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Start Closr with Windows?',
                style: TextStyle(
                  color: BesideColors.textPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Keep Closr running quietly in the system tray when Windows starts so you can receive files and messages from your paired devices anytime.\n\nYou can change this anytime in Settings.',
          style: TextStyle(
            color: BesideColors.textSecondary,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('startup_consent_decline_button'),
            onPressed: () async {
              await widget.state.markStartupConsentAsked();
              if (ctx.mounted) {
                safePopRoute(ctx);
              }
            },
            child: Text(
              'Not Now',
              style: TextStyle(color: BesideColors.textSecondary),
            ),
          ),
          FilledButton(
            key: const Key('startup_consent_accept_button'),
            onPressed: () async {
              await widget.state.setStartWithWindows(true);
              if (ctx.mounted) {
                safePopRoute(ctx);
              }
            },
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.teal,
              foregroundColor: Colors.white,
            ),
            child: const Text(
              'Start with Windows',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    _showingStartupConsent = false;
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (!widget.state.isPairingOpen && _pairingWindowRemaining > 0) {
      _pairingWindowTimer?.cancel();
      _pairingWindowRemaining = 0;
    }
    setState(() {});
    if (_isWindowHiddenInTray) {
      // Do not push modal dialogs onto the Navigator while hidden in the
      // system tray (Windows does not pump frames for SW_HIDE windows).
      // When the window is restored from the tray, _onStateChanged() will run
      // and open any request that is still pending.
      return;
    }
    _maybeShowStartupConsentDialog();

    // Check for incoming pairing event
    final incomingPairing = widget.state.activeIncomingPairing;
    if (incomingPairing != null && !_showingIncomingPairing) {
      _showingIncomingPairing = true;
      PairingSheet.showIncoming(context, widget.state, incomingPairing).then((_) {
        _showingIncomingPairing = false;
      });
    }

    // Check for incoming transfer event
    final incomingTransfer = widget.state.activeIncomingTransfer;
    if (incomingTransfer != null &&
        !_showingIncomingTransfer &&
        (incomingTransfer.transferId == null ||
            widget.state.isIncomingTransferPending(incomingTransfer.transferId))) {
      _showingIncomingTransfer = true;
      final isText = (incomingTransfer.fileName == 'Direct Message') ||
          (incomingTransfer.fileName?.contains('beside_text_') ?? false) ||
          (incomingTransfer.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);

      final dialogFuture = isText
          ? ReceiveMessageDialog.show(context, widget.state, incomingTransfer)
          : ReceiveDialog.show(context, widget.state, incomingTransfer);
      dialogFuture.then((_) {
        _showingIncomingTransfer = false;
        if (isText &&
            widget.state.lastReceivedMessage?.transferId ==
                incomingTransfer.transferId) {
          widget.state.clearLastReceivedMessage();
        }
        if (mounted && widget.state.activeIncomingTransfer != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _onStateChanged();
          });
        }
      });
    }

    // Check for auto-accepted / received text message
    final lastMsg = widget.state.lastReceivedMessage;
    if (lastMsg != null && !_showingIncomingMessage && !_showingIncomingTransfer) {
      _showingIncomingMessage = true;
      ReceiveMessageDialog.showReceived(context, widget.state, lastMsg).then((_) {
        _showingIncomingMessage = false;
        widget.state.clearLastReceivedMessage();
      });
    }

    // Check for available update prompt
    if (widget.state.shouldPromptUpdateDialog &&
        !_showingUpdateDialog &&
        !_showingStartupConsent &&
        !_showingIncomingPairing &&
        !_showingIncomingTransfer &&
        !_showingIncomingMessage) {
      _showingUpdateDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.state.shouldPromptUpdateDialog) {
          _showingUpdateDialog = false;
          return;
        }
        showUpdateAvailableDialog(context, widget.state).then((_) {
          _showingUpdateDialog = false;
        });
      });
    }
  }

  void _startPairingWindowTimer(int seconds) {
    _pairingWindowTimer?.cancel();
    setState(() {
      _pairingWindowRemaining = seconds;
    });

    _pairingWindowTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        if (_pairingWindowRemaining > 1) {
          _pairingWindowRemaining--;
        } else {
          _pairingWindowRemaining = 0;
          timer.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _deviceSearchController.dispose();
    _deviceSearchFocusNode.dispose();
    _feedbackCommentController.dispose();
    _feedbackAuthorController.dispose();
    widget.state.removeListener(_onStateChanged);
    _pairingWindowTimer?.cancel();
    _quickSendDebounceTimer?.cancel();
    super.dispose();
  }

  String _getDeviceCategory(String deviceName) {
    final lower = deviceName.toLowerCase();

    // 1. Tablets (Check before phones, e.g. "iPad", "Galaxy Tab", "Xiaomi Pad")
    if (lower.contains('ipad') ||
        lower.contains('tablet') ||
        lower.contains(' tab') ||
        lower.contains('tab ') ||
        lower.endsWith('tab') ||
        (!lower.contains('thinkpad') && lower.contains('pad')) ||
        lower.contains('kindle')) {
      return 'tablet';
    }

    // 2. Phones
    if (lower.contains('phone') ||
        lower.contains('iphone') ||
        lower.contains('android') ||
        lower.contains('pixel') ||
        lower.contains('galaxy') ||
        lower.contains('redmi') ||
        lower.contains('xiaomi') ||
        lower.contains('poco') ||
        lower.contains('oppo') ||
        lower.contains('vivo') ||
        lower.contains('oneplus') ||
        lower.contains('realme') ||
        lower.contains('motorola') ||
        lower.contains('moto') ||
        lower.contains('huawei') ||
        lower.contains('honor') ||
        lower.contains('mobile')) {
      return 'phone';
    }

    // 3. Laptops
    if (lower.contains('laptop') ||
        lower.contains('lap') ||
        lower.contains('macbook') ||
        lower.contains('notebook') ||
        lower.contains('chromebook') ||
        lower.contains('thinkpad') ||
        lower.contains('zenbook') ||
        lower.contains('yoga') ||
        lower.contains('ideapad') ||
        lower.contains('legion') ||
        lower.contains('vivobook') ||
        lower.contains('inspiron') ||
        lower.contains('latitude') ||
        lower.contains('xps') ||
        lower.contains('envy') ||
        lower.contains('spectre') ||
        lower.contains('pavilion')) {
      return 'laptop';
    }

    // 4. Desktops
    if (lower.contains('desktop') ||
        lower.contains('desk') ||
        lower.contains('workstation') ||
        lower.contains('imac') ||
        lower.contains('mac mini') ||
        lower.contains('mac studio') ||
        lower.contains('mac pro') ||
        lower.contains('tower') ||
        lower.contains('optiplex') ||
        lower.contains('rig') ||
        lower.contains('pc')) {
      return 'desktop';
    }

    // Default computer fallback: if it mentions windows, mac, or linux
    if (lower.contains('windows') || lower.contains('mac') || lower.contains('linux')) {
      return 'laptop';
    }

    return 'unknown';
  }

  void _onDropzoneSend(BuildContext context, bool isFolder) {
    final peers = widget.state.discoveredPeers;
    if (peers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No devices found nearby. Ensure another device running Closr is on the same Wi-Fi.'),
        ),
      );
      return;
    }

    if (peers.length == 1 && widget.state.deviceGroups.isEmpty) {
      SendSheet.show(context, widget.state, peers.first, autoPickFiles: !isFolder, autoPickFolder: isFolder);
      return;
    }

    _showPeerPickerModal(
      context: context,
      title: isFolder ? 'Select Folder Recipient' : 'Select File Recipient',
      subtitle: 'Choose recipient(s) or a group to start transferring',
      headerIcon: isFolder ? Icons.folder_open_rounded : Icons.file_upload_outlined,
      peers: peers,
      actionLabel: 'Send',
      actionIcon: Icons.arrow_forward_rounded,
      onSelect: (peer) {
        SendSheet.show(context, widget.state, peer, autoPickFiles: !isFolder, autoPickFolder: isFolder);
      },
      onMultiSelect: (selected) async {
        widget.state.clearPeerSelection();
        for (final p in selected) {
          widget.state.togglePeerSelection(p);
        }
        await _sendToSelectedPeers(context, widget.state, isFolder: isFolder);
      },
    );
  }

  void _onDropzoneSendMessage(BuildContext context, List<DiscoveredPeerCard> peers) {
    final groups = widget.state.deviceGroups;
    if (peers.isEmpty && groups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No devices or groups found. Ensure another device running Closr is on the same Wi-Fi, or create a group in Chats.'),
        ),
      );
      return;
    }

    if (peers.length == 1 && groups.isEmpty) {
      ChatScreen.show(context, widget.state, peers.first);
      return;
    }

    _showPeerPickerModal(
      context: context,
      title: 'Chat & Conversations',
      subtitle: 'Select a nearby device or group to open conversation',
      headerIcon: Icons.forum_rounded,
      peers: peers,
      actionLabel: 'Chat',
      actionIcon: Icons.chat_bubble_rounded,
      onSelect: (peer) {
        ChatScreen.show(context, widget.state, peer);
      },
      onSelectGroup: (group) {
        GroupChatScreen.show(context, widget.state, group);
      },
    );
  }

  void _showPeerPickerModal({
    required BuildContext context,
    Key? modalKey,
    required String title,
    required String subtitle,
    required IconData headerIcon,
    required List<DiscoveredPeerCard> peers,
    required String actionLabel,
    required IconData actionIcon,
    required void Function(DiscoveredPeerCard peer) onSelect,
    void Function(List<DiscoveredPeerCard> peers)? onMultiSelect,
    void Function(DeviceGroup group)? onSelectGroup,
  }) {
    final selectedFps = <String>{};
    final initialGroups = widget.state.deviceGroups;
    int activeTab = (peers.isEmpty && initialGroups.isNotEmpty) ? 1 : 0; // 0 = Devices, 1 = Groups

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final mediaQuery = MediaQuery.of(ctx);
        final bottomSafe = mediaQuery.padding.bottom;

        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final groups = widget.state.deviceGroups;
            final trustedPeers = peers.where((p) => p.isTrusted).toList();
            final allTrustedSelected = trustedPeers.isNotEmpty &&
                trustedPeers.every((p) => selectedFps.contains(p.fingerprint));

            return Center(
              key: modalKey,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Container(
                  margin: EdgeInsets.fromLTRB(14, 12, 14, bottomSafe > 0 ? bottomSafe + 8 : 16),
                  decoration: BoxDecoration(
                    color: BesideColors.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: BesideColors.borderSubtle, width: 1.5),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Header
                          Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: BesideColors.tealSoft,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: BesideColors.teal.withValues(alpha: 0.25),
                                    width: 1,
                                  ),
                                ),
                                child: Icon(headerIcon, color: BesideColors.teal, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      title,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: BesideColors.textPrimary,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: BesideColors.textSecondary,
                                        fontWeight: FontWeight.w400,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () => safePopRoute(ctx),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                color: BesideColors.textSecondary,
                                tooltip: 'Close',
                                style: IconButton.styleFrom(
                                  backgroundColor: BesideColors.surfaceRaised,
                                  padding: const EdgeInsets.all(6),
                                  minimumSize: const Size(32, 32),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Divider(
                            color: BesideColors.borderSubtle,
                            height: 1,
                            thickness: 1,
                          ),
                          const SizedBox(height: 14),

                          // Segmented Tabs: Devices | Groups (shown when multi-select/group send or chat is supported)
                          if (onMultiSelect != null || onSelectGroup != null || groups.isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: BesideColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: BesideColors.borderSubtle, width: 1),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      key: const Key('peer_picker_tab_devices'),
                                      borderRadius: BorderRadius.circular(9),
                                      onTap: () => setModalState(() => activeTab = 0),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        decoration: BoxDecoration(
                                          color: activeTab == 0
                                              ? BesideColors.teal.withValues(alpha: 0.16)
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(9),
                                          border: activeTab == 0
                                              ? Border.all(color: BesideColors.teal.withValues(alpha: 0.45), width: 1)
                                              : null,
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.devices_rounded,
                                              size: 15,
                                              color: activeTab == 0 ? BesideColors.teal : BesideColors.textSecondary,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Devices (${peers.length})',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: activeTab == 0 ? FontWeight.w700 : FontWeight.w500,
                                                color: activeTab == 0 ? BesideColors.teal : BesideColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: InkWell(
                                      key: const Key('peer_picker_tab_groups'),
                                      borderRadius: BorderRadius.circular(9),
                                      onTap: () => setModalState(() => activeTab = 1),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        decoration: BoxDecoration(
                                          color: activeTab == 1
                                              ? BesideColors.teal.withValues(alpha: 0.16)
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(9),
                                          border: activeTab == 1
                                              ? Border.all(color: BesideColors.teal.withValues(alpha: 0.45), width: 1)
                                              : null,
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.workspaces_outline,
                                              size: 15,
                                              color: activeTab == 1 ? BesideColors.teal : BesideColors.textSecondary,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Groups (${groups.length})',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: activeTab == 1 ? FontWeight.w700 : FontWeight.w500,
                                                color: activeTab == 1 ? BesideColors.teal : BesideColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          // Tab 0: Devices List
                          if (activeTab == 0) ...[
                            if (onMultiSelect != null && trustedPeers.length > 1) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8, left: 2, right: 2),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.checklist_rtl_rounded,
                                      size: 14,
                                      color: BesideColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        selectedFps.isEmpty
                                            ? 'Check multiple devices or tap $actionLabel on one'
                                            : '${selectedFps.length} of ${trustedPeers.length} selected',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w500,
                                          color: BesideColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      key: const Key('peer_picker_select_all_button'),
                                      borderRadius: BorderRadius.circular(6),
                                      onTap: () {
                                        setModalState(() {
                                          if (allTrustedSelected) {
                                            selectedFps.clear();
                                          } else {
                                            if (!widget.state.isPro && trustedPeers.length > 1) {
                                              showProUpgradeSheet(context, widget.state);
                                              return;
                                            }
                                            for (final p in trustedPeers) {
                                              selectedFps.add(p.fingerprint);
                                            }
                                          }
                                        });
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                        child: Text(
                                          allTrustedSelected ? 'Clear' : 'Select All',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: BesideColors.teal,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: mediaQuery.size.height * 0.50,
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: peers.map((peer) {
                                    final isSelected = selectedFps.contains(peer.fingerprint);
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? BesideColors.tealSoft.withValues(alpha: 0.15)
                                            : BesideColors.surfaceRaised,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: isSelected ? BesideColors.teal : BesideColors.borderSubtle,
                                          width: isSelected ? 1.5 : 1,
                                        ),
                                      ),
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(16),
                                          onTap: () {
                                            if (!peer.isTrusted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: Text('Pair with ${peer.deviceName} first to send files'),
                                                  duration: const Duration(seconds: 2),
                                                ),
                                              );
                                              return;
                                            }
                                            if (selectedFps.isNotEmpty) {
                                              setModalState(() {
                                                if (isSelected) {
                                                  selectedFps.remove(peer.fingerprint);
                                                } else {
                                                  if (!widget.state.isPro) {
                                                    showProUpgradeSheet(context, widget.state);
                                                    return;
                                                  }
                                                  selectedFps.add(peer.fingerprint);
                                                }
                                              });
                                              return;
                                            }
                                            if (!safePopRoute(ctx)) return;
                                            onSelect(peer);
                                          },
                                          splashColor: BesideColors.teal.withValues(alpha: 0.12),
                                          highlightColor: BesideColors.teal.withValues(alpha: 0.06),
                                          hoverColor: BesideColors.hoverFill,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                            child: Row(
                                              children: [
                                                if (onMultiSelect != null && peer.isTrusted) ...[
                                                  Padding(
                                                    padding: const EdgeInsets.only(right: 10),
                                                    child: InkWell(
                                                      key: Key('peer_picker_select_${peer.instanceName}'),
                                                      borderRadius: BorderRadius.circular(8),
                                                      onTap: () {
                                                        setModalState(() {
                                                          if (isSelected) {
                                                            selectedFps.remove(peer.fingerprint);
                                                          } else {
                                                            if (selectedFps.isNotEmpty && !widget.state.isPro) {
                                                              showProUpgradeSheet(context, widget.state);
                                                              return;
                                                            }
                                                            selectedFps.add(peer.fingerprint);
                                                          }
                                                        });
                                                      },
                                                      child: Icon(
                                                        isSelected
                                                            ? Icons.check_circle_rounded
                                                            : Icons.radio_button_unchecked_rounded,
                                                        size: 20,
                                                        color: isSelected ? BesideColors.teal : BesideColors.textSecondary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                Stack(
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    Container(
                                                      width: 44,
                                                      height: 44,
                                                      decoration: BoxDecoration(
                                                        color: BesideColors.tile,
                                                        borderRadius: BorderRadius.circular(12),
                                                        border: Border.all(color: BesideColors.border, width: 1),
                                                      ),
                                                      child: Center(
                                                        child: DeviceSvgImage(
                                                          deviceType: peer.deviceType,
                                                          deviceName: peer.deviceName,
                                                          width: 26,
                                                          height: 26,
                                                        ),
                                                      ),
                                                    ),
                                                    Positioned(
                                                      right: -2,
                                                      bottom: -2,
                                                      child: Container(
                                                        width: 11,
                                                        height: 11,
                                                        decoration: BoxDecoration(
                                                          color: BesideColors.verified,
                                                          shape: BoxShape.circle,
                                                          border: Border.all(color: BesideColors.surface, width: 2),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(width: 14),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              peer.deviceName,
                                                              style: TextStyle(
                                                                fontSize: 14,
                                                                fontWeight: FontWeight.w600,
                                                                color: BesideColors.textPrimary,
                                                              ),
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                            ),
                                                          ),
                                                          if (peer.isTrusted) ...[
                                                            const SizedBox(width: 5),
                                                            Icon(
                                                              Icons.verified_rounded,
                                                              size: 14,
                                                              color: BesideColors.verified,
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        !peer.isTrusted
                                                            ? 'Pair first to enable file transfer'
                                                            : _buildSecondaryDeviceDescription(peer),
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight: FontWeight.w500,
                                                          color: !peer.isTrusted ? BesideColors.amber : BesideColors.textSecondary,
                                                        ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                if (!peer.isTrusted) ...[
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: BesideColors.amber.withValues(alpha: 0.15),
                                                      borderRadius: BorderRadius.circular(8),
                                                      border: Border.all(color: BesideColors.amber.withValues(alpha: 0.3)),
                                                    ),
                                                    child: Text(
                                                      'Pair first',
                                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: BesideColors.amber),
                                                    ),
                                                  ),
                                                ] else ...[
                                                  InkWell(
                                                    borderRadius: BorderRadius.circular(10),
                                                    onTap: () {
                                                      if (!safePopRoute(ctx)) return;
                                                      onSelect(peer);
                                                    },
                                                    child: Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                      decoration: BoxDecoration(
                                                        color: isSelected ? BesideColors.teal : BesideColors.tealSoft,
                                                        borderRadius: BorderRadius.circular(10),
                                                        border: Border.all(
                                                          color: BesideColors.teal.withValues(alpha: 0.25),
                                                          width: 1,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Icon(
                                                            actionIcon,
                                                            size: 13,
                                                            color: isSelected ? Colors.black : BesideColors.teal,
                                                          ),
                                                          const SizedBox(width: 4),
                                                          Text(
                                                            actionLabel,
                                                            style: TextStyle(
                                                              fontSize: 12,
                                                              fontWeight: FontWeight.w700,
                                                              color: isSelected ? Colors.black : BesideColors.teal,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 2),
                                                          Icon(
                                                            Icons.chevron_right_rounded,
                                                            size: 14,
                                                            color: isSelected ? Colors.black : BesideColors.teal,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                            if (selectedFps.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  key: const Key('peer_picker_send_selected_button'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: BesideColors.teal,
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  ),
                                  icon: const Icon(Icons.send_rounded, size: 18),
                                  label: Text(
                                    'Send to ${selectedFps.length} Device${selectedFps.length == 1 ? "" : "s"}',
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                  ),
                                  onPressed: () {
                                    if (!safePopRoute(ctx)) return;
                                    final chosen = peers.where((p) => selectedFps.contains(p.fingerprint)).toList();
                                    if (chosen.length == 1) {
                                      onSelect(chosen.first);
                                    } else {
                                      onMultiSelect?.call(chosen);
                                    }
                                  },
                                ),
                              ),
                            ],
                          ] else ...[
                            // Tab 1: Groups List
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: mediaQuery.size.height * 0.50,
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (groups.isEmpty)
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                                        decoration: BoxDecoration(
                                          color: BesideColors.surfaceRaised,
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: BesideColors.borderSubtle, width: 1),
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.workspaces_outline,
                                              size: 30,
                                              color: BesideColors.textMuted,
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              'No device groups yet',
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: BesideColors.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'Create a group (e.g. Work Devices, Phones) to send files to all members in one tap.',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: BesideColors.textSecondary,
                                                height: 1.35,
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            OutlinedButton.icon(
                                              key: const Key('peer_picker_new_group_button'),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: BesideColors.teal,
                                                side: BorderSide(color: BesideColors.teal.withValues(alpha: 0.45)),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                              ),
                                              icon: const Icon(Icons.add_rounded, size: 15),
                                              label: const Text('Create Group', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                              onPressed: () {
                                                _showCreateGroupDialog(context, widget.state);
                                              },
                                            ),
                                          ],
                                        ),
                                      )
                                    else ...[
                                      ...groups.map((group) {
                                        final onlineGroupPeers = widget.state.discoveredPeers
                                            .where((p) =>
                                                p.isTrusted &&
                                                group.peerFingerprints.contains(p.fingerprint) &&
                                                (p.addresses.isNotEmpty || p.endpoints.isNotEmpty))
                                            .toList();
                                        final totalCount = group.peerFingerprints.length;
                                        final onlineCount = onlineGroupPeers.length;
                                        final offlineCount = math.max(0, totalCount - onlineCount);
                                        final memberNames = onlineGroupPeers.map((p) => p.deviceName).join(', ');

                                        return Container(
                                          key: Key('peer_picker_group_${group.id}'),
                                          margin: const EdgeInsets.only(bottom: 8),
                                          decoration: BoxDecoration(
                                            color: BesideColors.surfaceRaised,
                                            borderRadius: BorderRadius.circular(16),
                                            border: Border.all(
                                              color: onlineCount > 0
                                                  ? BesideColors.teal.withValues(alpha: 0.35)
                                                  : BesideColors.borderSubtle,
                                              width: 1,
                                            ),
                                          ),
                                          child: Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(16),
                                              onTap: () {
                                                if (onSelectGroup != null) {
                                                  if (!safePopRoute(ctx)) return;
                                                  onSelectGroup(group);
                                                  return;
                                                }
                                                if (!widget.state.isPro) {
                                                  safePopRoute(ctx);
                                                  showProUpgradeSheet(context, widget.state);
                                                  return;
                                                }
                                                if (onlineGroupPeers.isEmpty) {
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text('No devices in "${group.name}" are currently online'),
                                                      duration: const Duration(seconds: 2),
                                                    ),
                                                  );
                                                  return;
                                                }
                                                if (!safePopRoute(ctx)) return;
                                                if (offlineCount > 0) {
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        'Sending to $onlineCount online device${onlineCount == 1 ? "" : "s"} in "${group.name}" ($offlineCount offline)',
                                                      ),
                                                      duration: const Duration(seconds: 3),
                                                    ),
                                                  );
                                                }
                                                if (onlineGroupPeers.length == 1) {
                                                  onSelect(onlineGroupPeers.first);
                                                } else if (onMultiSelect != null) {
                                                  onMultiSelect(onlineGroupPeers);
                                                }
                                              },
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                                child: Row(
                                                  children: [
                                                    Container(
                                                      width: 44,
                                                      height: 44,
                                                      decoration: BoxDecoration(
                                                        color: BesideColors.tile,
                                                        borderRadius: BorderRadius.circular(12),
                                                        border: Border.all(color: BesideColors.border, width: 1),
                                                      ),
                                                      child: Center(
                                                        child: Icon(
                                                          Icons.workspaces_rounded,
                                                          size: 22,
                                                          color: onlineCount > 0 ? BesideColors.teal : BesideColors.textMuted,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 14),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Row(
                                                            children: [
                                                              Flexible(
                                                                child: Text(
                                                                  group.name,
                                                                  style: TextStyle(
                                                                    fontSize: 14,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: BesideColors.textPrimary,
                                                                  ),
                                                                  maxLines: 1,
                                                                  overflow: TextOverflow.ellipsis,
                                                                ),
                                                              ),
                                                              const SizedBox(width: 6),
                                                              Container(
                                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                                decoration: BoxDecoration(
                                                                  color: onlineCount > 0
                                                                      ? BesideColors.verified.withValues(alpha: 0.14)
                                                                      : BesideColors.surface,
                                                                  borderRadius: BorderRadius.circular(8),
                                                                ),
                                                                child: Text(
                                                                  '$onlineCount/$totalCount online',
                                                                  style: TextStyle(
                                                                    fontSize: 10,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: onlineCount > 0
                                                                        ? BesideColors.verified
                                                                        : BesideColors.textMuted,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                          const SizedBox(height: 3),
                                                          Text(
                                                            onlineCount > 0
                                                                ? memberNames
                                                                : 'All members currently offline',
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              fontWeight: FontWeight.w500,
                                                              color: BesideColors.textSecondary,
                                                            ),
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Container(
                                                      key: Key('peer_picker_group_send_${group.id}'),
                                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                      decoration: BoxDecoration(
                                                        color: (onSelectGroup != null || onlineCount > 0)
                                                            ? BesideColors.tealSoft
                                                            : BesideColors.surface,
                                                        borderRadius: BorderRadius.circular(10),
                                                        border: Border.all(
                                                          color: (onSelectGroup != null || onlineCount > 0)
                                                              ? BesideColors.teal.withValues(alpha: 0.25)
                                                              : BesideColors.borderSubtle,
                                                          width: 1,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Icon(
                                                            actionIcon,
                                                            size: 13,
                                                            color: (onSelectGroup != null || onlineCount > 0) ? BesideColors.teal : BesideColors.textMuted,
                                                          ),
                                                          const SizedBox(width: 4),
                                                          Text(
                                                            actionLabel,
                                                            style: TextStyle(
                                                              fontSize: 12,
                                                              fontWeight: FontWeight.w700,
                                                              color: (onSelectGroup != null || onlineCount > 0) ? BesideColors.teal : BesideColors.textMuted,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 2),
                                                          Icon(
                                                            Icons.chevron_right_rounded,
                                                            size: 14,
                                                            color: (onSelectGroup != null || onlineCount > 0) ? BesideColors.teal : BesideColors.textMuted,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton.icon(
                                          key: const Key('peer_picker_new_group_button'),
                                          onPressed: () => _showCreateGroupDialog(context, widget.state),
                                          icon: Icon(Icons.add_rounded, size: 15, color: BesideColors.teal),
                                          label: Text(
                                            'New Group',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: BesideColors.teal,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _sendToSelectedPeers(
    BuildContext context,
    BesideState state, {
    required bool isFolder,
  }) async {
    final peers = state.selectedPeers;
    if (peers.isEmpty) return;
    if (peers.length > 1 && !state.isPro) {
      await showProUpgradeSheet(context, state);
      return;
    }
    final List<AppBatchSendItem> items;
    if (isFolder) {
      if (!state.isPro) {
        await showProUpgradeSheet(context, state);
        return;
      }
      items = await PlatformService.pickDirectory();
    } else {
      items = await PlatformService.pickFiles();
    }
    if (items.isEmpty) return;
    if (!state.isPro && items.length > BesideState.freeMaxFilesPerTransfer) {
      if (context.mounted) {
        await showProUpgradeSheet(context, state);
      }
      return;
    }
    int totalBytes = 0;
    for (final item in items) {
      final file = File(item.localPath);
      if (file.existsSync()) {
        final size = file.lengthSync();
        if (!state.isPro && size > BesideState.freeMaxFileSizeBytes) {
          if (context.mounted) {
            await showProUpgradeSheet(context, state);
          }
          return;
        }
        totalBytes += size;
      }
    }
    try {
      final sessId = await state.startMultiPeerSendJob(
        peers: peers,
        items: items,
        totalBytes: totalBytes,
      );
      state.clearPeerSelection();
      if (context.mounted) {
        MultiPeerTransferSheet.show(context, state, sessionId: sessId);
      }
    } catch (e) {
      if (context.mounted) {
        if (e.toString().contains('BESIDE_PRO_REQUIRED') || e.toString().contains('PRO_FEATURE_REQUIRED')) {
          await showProUpgradeSheet(context, state);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to start transfer: $e')));
        }
      }
    }
  }

  Widget _buildMultiSelectActionBar(BuildContext context, BesideState state) {
    final count = state.selectedPeerCount;
    return Container(
      key: const Key('multi_select_action_bar'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BesideColors.border, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: BesideColors.isDark ? 0.30 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BesideColors.borderSubtle, width: 1),
                ),
                child: Icon(Icons.check_circle_rounded, color: BesideColors.textPrimary, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$count selected',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: BesideColors.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Ready to broadcast to selected devices',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: BesideColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Clear selection',
                icon: const Icon(Icons.close_rounded, size: 18),
                color: BesideColors.textSecondary,
                style: IconButton.styleFrom(
                  backgroundColor: BesideColors.surfaceRaised,
                  visualDensity: VisualDensity.standard,
                  minimumSize: const Size(32, 32),
                  padding: const EdgeInsets.all(6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: BesideColors.borderSubtle, width: 1),
                  ),
                ),
                onPressed: () => state.clearPeerSelection(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: BesideColors.buttonPrimary,
                      foregroundColor: BesideColors.buttonPrimaryForeground,
                      visualDensity: VisualDensity.standard,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.file_upload_outlined, size: 17),
                    label: const Text(
                      'Send Files',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => _sendToSelectedPeers(context, state, isFolder: false),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: BesideColors.surfaceRaised,
                      foregroundColor: BesideColors.textPrimary,
                      visualDensity: VisualDensity.standard,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(0, 42),
                      side: BorderSide(color: BesideColors.border, width: 1.2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text(
                      'Send Folder',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => _sendToSelectedPeers(context, state, isFolder: true),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceGroupPills(BuildContext context, BesideState state) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // Add Group button
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _showCreateGroupDialog(context, state),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: BesideColors.surfaceRaised,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BesideColors.borderSubtle, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, size: 15, color: BesideColors.teal),
                const SizedBox(width: 4),
                Text(
                  'New Group',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.teal,
                  ),
                ),
              ],
            ),
          ),
        ),
        ...state.deviceGroups.map((group) {
          final onlineMembers = state.discoveredPeers
              .where((p) => group.peerFingerprints.contains(p.fingerprint) && (p.addresses.isNotEmpty || p.endpoints.isNotEmpty))
              .length;
          final isAllOnline = onlineMembers == group.peerFingerprints.length && group.peerFingerprints.isNotEmpty;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                final res = state.selectDeviceGroup(group);
                if (res['error'] != null) {
                  if (res['error'] == 'BESIDE_PRO_REQUIRED') {
                    showProUpgradeSheet(context, state);
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(res['error']!)),
                    );
                  }
                  return;
                }
                final online = res['online'] as int;
                final offline = res['offline'] as int;
                if (offline > 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('${group.name}: $online device${online == 1 ? "" : "s"} selected ($offline offline)'),
                      duration: const Duration(seconds: 3),
                    ),
                  );
                }
              },
              onLongPress: () => _showEditGroupDialog(context, state, group),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BesideColors.borderSubtle, width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isAllOnline
                            ? BesideColors.verified
                            : (onlineMembers > 0 ? BesideColors.amber : BesideColors.textMuted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${group.name} (${group.peerFingerprints.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: BesideColors.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _showEditGroupDialog(context, state, group),
                      child: Icon(Icons.more_vert_rounded, size: 14, color: BesideColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  void _showCreateGroupDialog(BuildContext context, BesideState state) {
    if (!state.isPro) {
      showProUpgradeSheet(context, state);
      return;
    }
    final nameCtrl = TextEditingController();
    final selectedFps = <String>{};
    final trusted = state.trustedPeers;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final canSubmit = nameCtrl.text.trim().isNotEmpty && selectedFps.isNotEmpty;
            return Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Container(
                  decoration: BoxDecoration(
                    color: BesideColors.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: BesideColors.borderSubtle, width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.48),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: BesideColors.borderSubtle),
                            ),
                            child: Icon(Icons.groups_rounded, color: BesideColors.textPrimary, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'New Device Group',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w800,
                                    color: BesideColors.textPrimary,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Synced automatically across all member devices',
                                  style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary, size: 20),
                            style: IconButton.styleFrom(
                              backgroundColor: BesideColors.surfaceRaised,
                              padding: const EdgeInsets.all(6),
                              minimumSize: const Size(32, 32),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Divider(height: 1, color: BesideColors.borderSubtle),
                      const SizedBox(height: 16),
                      Text(
                        'GROUP NAME',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: BesideColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: nameCtrl,
                        autofocus: true,
                        onChanged: (_) => setDialogState(() {}),
                        style: TextStyle(color: BesideColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          hintText: 'e.g. Work Devices, Home Lab, Studio',
                          hintStyle: TextStyle(fontSize: 13.5, color: BesideColors.textMuted),
                          prefixIcon: Icon(Icons.label_outline_rounded, size: 18, color: BesideColors.textSecondary),
                          filled: true,
                          fillColor: BesideColors.surfaceRaised,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.textSecondary, width: 1.2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Text(
                            'SELECT PAIRED DEVICES',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: BesideColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selectedFps.isNotEmpty ? BesideColors.border : BesideColors.borderSubtle,
                              ),
                            ),
                            child: Text(
                              '${selectedFps.length} selected',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: selectedFps.isNotEmpty ? BesideColors.textPrimary : BesideColors.textMuted,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (trusted.length > 1)
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                setDialogState(() {
                                  if (selectedFps.length == trusted.length) {
                                    selectedFps.clear();
                                  } else {
                                    for (final p in trusted) {
                                      selectedFps.add(p.fingerprint);
                                    }
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                child: Text(
                                  selectedFps.length == trusted.length ? 'Clear All' : 'Select All',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: BesideColors.textPrimary),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (trusted.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: BesideColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: BesideColors.borderSubtle),
                          ),
                          child: Text(
                            'No paired devices available. Pair devices first to add them to a group.',
                            style: TextStyle(fontSize: 12.5, color: BesideColors.textSecondary),
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 240),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: trusted.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final peer = trusted[idx];
                              final isChecked = selectedFps.contains(peer.fingerprint);
                              final resolved = state.resolvePeerCard(peer.fingerprint);
                              final isOnline = state.discoveredPeers.any(
                                (d) => d.fingerprint.trim().toLowerCase() == peer.fingerprint.trim().toLowerCase(),
                              );
                              return Material(
                                color: isChecked
                                    ? BesideColors.hoverFill
                                    : BesideColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(14),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () {
                                    setDialogState(() {
                                      if (isChecked) {
                                        selectedFps.remove(peer.fingerprint);
                                      } else {
                                        selectedFps.add(peer.fingerprint);
                                      }
                                    });
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: isChecked
                                            ? BesideColors.textPrimary.withValues(alpha: 0.25)
                                            : BesideColors.borderSubtle,
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        BesideDeviceAvatar(
                                          category: resolved.deviceType,
                                          fallbackName: peer.deviceName,
                                          size: 38,
                                          isOnline: isOnline,
                                          isTrusted: true,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                peer.deviceName,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: BesideColors.textPrimary,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                isOnline ? 'Online on local Wi-Fi' : 'Offline · Syncs when online',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: isOnline ? BesideColors.teal : BesideColors.textMuted,
                                                  fontWeight: isOnline ? FontWeight.w600 : FontWeight.w400,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        AnimatedContainer(
                                          duration: const Duration(milliseconds: 140),
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isChecked ? BesideColors.textPrimary : Colors.transparent,
                                            border: Border.all(
                                              color: isChecked ? BesideColors.textPrimary : BesideColors.textSecondary,
                                              width: 1.8,
                                            ),
                                          ),
                                          child: isChecked
                                              ? Icon(Icons.check_rounded, size: 14, color: BesideColors.buttonPrimaryForeground)
                                              : null,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 44,
                              child: OutlinedButton(
                                onPressed: () => Navigator.pop(ctx),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: BesideColors.textPrimary,
                                  backgroundColor: BesideColors.surfaceRaised,
                                  visualDensity: VisualDensity.standard,
                                  side: BorderSide(color: BesideColors.borderSubtle),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: SizedBox(
                              height: 44,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: BesideColors.buttonPrimary,
                                  foregroundColor: BesideColors.buttonPrimaryForeground,
                                  disabledBackgroundColor: BesideColors.surfaceRaised,
                                  disabledForegroundColor: BesideColors.textMuted,
                                  visualDensity: VisualDensity.standard,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: canSubmit ? BesideColors.buttonPrimary : BesideColors.borderSubtle,
                                    ),
                                  ),
                                ),
                                onPressed: !canSubmit
                                    ? null
                                    : () async {
                                        final name = nameCtrl.text.trim();
                                        if (name.isEmpty) return;
                                        await state.createDeviceGroup(
                                          name: name,
                                          peerFingerprints: selectedFps.toList(),
                                        );
                                        if (ctx.mounted) Navigator.pop(ctx);
                                      },
                                icon: const Icon(Icons.groups_rounded, size: 18),
                                label: const Text('Create Group', style: TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showEditGroupDialog(BuildContext context, BesideState state, DeviceGroup group) {
    final nameCtrl = TextEditingController(text: group.name);
    final selectedFps = Set<String>.from(group.peerFingerprints);
    final trusted = state.trustedPeers;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final canSave = nameCtrl.text.trim().isNotEmpty && selectedFps.isNotEmpty;
            return Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Container(
                  decoration: BoxDecoration(
                    color: BesideColors.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: BesideColors.borderSubtle, width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.48),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: BesideColors.borderSubtle),
                            ),
                            child: Icon(Icons.edit_rounded, color: BesideColors.textPrimary, size: 19),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Edit Group · ${group.name}',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: BesideColors.textPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Changes sync automatically with group members',
                                  style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary, size: 20),
                            style: IconButton.styleFrom(
                              backgroundColor: BesideColors.surfaceRaised,
                              padding: const EdgeInsets.all(6),
                              minimumSize: const Size(32, 32),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Divider(height: 1, color: BesideColors.borderSubtle),
                      const SizedBox(height: 16),
                      Text(
                        'GROUP NAME',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: BesideColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: nameCtrl,
                        onChanged: (_) => setDialogState(() {}),
                        style: TextStyle(color: BesideColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          prefixIcon: Icon(Icons.label_outline_rounded, size: 18, color: BesideColors.textSecondary),
                          filled: true,
                          fillColor: BesideColors.surfaceRaised,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.textSecondary, width: 1.2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'GROUP MEMBERS (${selectedFps.length})',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: BesideColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: trusted.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final peer = trusted[idx];
                            final isChecked = selectedFps.contains(peer.fingerprint);
                            final resolved = state.resolvePeerCard(peer.fingerprint);
                            final isOnline = state.discoveredPeers.any(
                              (d) => d.fingerprint.trim().toLowerCase() == peer.fingerprint.trim().toLowerCase(),
                            );
                            return Material(
                              color: isChecked
                                  ? BesideColors.hoverFill
                                  : BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  setDialogState(() {
                                    if (isChecked) {
                                      selectedFps.remove(peer.fingerprint);
                                    } else {
                                      selectedFps.add(peer.fingerprint);
                                    }
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isChecked
                                          ? BesideColors.textPrimary.withValues(alpha: 0.25)
                                          : BesideColors.borderSubtle,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      BesideDeviceAvatar(
                                        category: resolved.deviceType,
                                        fallbackName: peer.deviceName,
                                        size: 38,
                                        isOnline: isOnline,
                                        isTrusted: true,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              peer.deviceName,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: BesideColors.textPrimary,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              isOnline ? 'Online on local Wi-Fi' : 'Offline',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: isOnline ? BesideColors.teal : BesideColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      AnimatedContainer(
                                        duration: const Duration(milliseconds: 140),
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isChecked ? BesideColors.textPrimary : Colors.transparent,
                                          border: Border.all(
                                            color: isChecked ? BesideColors.textPrimary : BesideColors.textSecondary,
                                            width: 1.8,
                                          ),
                                        ),
                                        child: isChecked
                                            ? Icon(Icons.check_rounded, size: 14, color: BesideColors.buttonPrimaryForeground)
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          SizedBox(
                            height: 44,
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                await state.deleteDeviceGroup(group.id);
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: BesideColors.danger,
                                backgroundColor: BesideColors.dangerBg,
                                visualDensity: VisualDensity.standard,
                                side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.45)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              icon: const Icon(Icons.delete_outline_rounded, size: 17),
                              label: const Text('Delete', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const Spacer(),
                          SizedBox(
                            height: 44,
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: BesideColors.textPrimary,
                                backgroundColor: BesideColors.surfaceRaised,
                                visualDensity: VisualDensity.standard,
                                side: BorderSide(color: BesideColors.borderSubtle),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 44,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: BesideColors.buttonPrimary,
                                foregroundColor: BesideColors.buttonPrimaryForeground,
                                disabledBackgroundColor: BesideColors.surfaceRaised,
                                disabledForegroundColor: BesideColors.textMuted,
                                visualDensity: VisualDensity.standard,
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: !canSave
                                  ? null
                                  : () async {
                                      final name = nameCtrl.text.trim();
                                      if (name.isEmpty) return;
                                      await state.updateDeviceGroup(
                                        group.copyWith(name: name, peerFingerprints: selectedFps.toList()),
                                      );
                                      if (ctx.mounted) Navigator.pop(ctx);
                                    },
                              child: const Text('Save Changes', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final devInfo = state.deviceInfo;
    final peers = state.discoveredPeers;

    if (devInfo == null) {
      return Scaffold(
        backgroundColor: BesideColors.canvas,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: BesideColors.border, width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: BesideColors.isDark ? 0.4 : 0.1),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: ClosrAppLogo(
                    size: 50,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Closr',
                style: TextStyle(
                  fontFamily: 'Fraunces',
                  fontWeight: FontWeight.bold,
                  fontSize: 26,
                  letterSpacing: 0.5,
                  color: BesideColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Fast. Private. Together.',
                style: TextStyle(
                  fontSize: 13,
                  color: BesideColors.textSecondary,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(BesideColors.emerald),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Starting secure peer engine...',
                style: TextStyle(
                  fontSize: 12,
                  color: BesideColors.textMuted,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: BesideColors.canvas,
      appBar: AppBar(
        backgroundColor: BesideColors.header,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(
          bottom: BorderSide(color: BesideColors.border, width: 1),
        ),
        titleSpacing: 8,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BesideColors.border, width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: BesideColors.shadowMedium,
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: ClosrAppLogo(
                    size: 24,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Closr',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                  letterSpacing: 0.3,
                  color: BesideColors.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: const Key('header_license_badge'),
                borderRadius: BorderRadius.circular(999),
                onTap: () => showProUpgradeSheet(context, state),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: state.isPro
                        ? BesideColors.emeraldSubtle
                        : BesideColors.coralSubtle,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: state.isPro
                          ? BesideColors.emerald.withValues(alpha: 0.4)
                          : BesideColors.coral.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    state.isPro ? 'PRO' : 'FREE',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: state.isPro
                          ? BesideColors.emerald
                          : BesideColors.coral,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: state.isListening ? BesideColors.verified : BesideColors.textMuted,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
        actions: [
          // Pairing Window Action Icon
          IconButton(
            key: const Key('home_pairing_shield_button'),
            tooltip: _pairingWindowRemaining > 0
                ? 'Pairing Active (${_pairingWindowRemaining}s remaining) • Tap to cancel'
                : 'Open Pairing Window (60s)',
            icon: Badge(
              isLabelVisible: _pairingWindowRemaining > 0,
              backgroundColor: BesideColors.amber,
              smallSize: 8,
              child: Icon(
                _pairingWindowRemaining > 0 ? Icons.shield_rounded : Icons.shield_outlined,
                color: _pairingWindowRemaining > 0 ? BesideColors.amber : BesideColors.textSecondary,
                size: 20,
              ),
            ),
            onPressed: () async {
              if (_pairingWindowRemaining > 0) {
                await state.closePairing();
                _pairingWindowTimer?.cancel();
                setState(() => _pairingWindowRemaining = 0);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Pairing window closed. Tap shield anytime to pair a new device.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              } else if (!state.isPro &&
                  state.trustedPeers.length >= BesideState.freeMaxTrustedDevices) {
                await showProUpgradeSheet(
                  context,
                  state,
                  reason:
                      'Closr Free supports up to ${BesideState.freeMaxTrustedDevices} trusted paired device. Unlock Closr Pro to pair unlimited devices.',
                );
              } else {
                final messenger = ScaffoldMessenger.of(context);
                await state.openPairing(durationSecs: 60);
                _startPairingWindowTimer(60);
                if (mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Pairing window open for 60 seconds (allows 1 device to pair)'),
                      duration: Duration(seconds: 3),
                    ),
                  );
                }
              }
            },
          ),

          // Theme Mode Toggle
          IconButton(
            tooltip: state.isDarkMode ? 'Switch to Light Mode' : 'Switch to Dark Mode',
            icon: Icon(
              state.isDarkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              color: BesideColors.textSecondary,
              size: 20,
            ),
            onPressed: () {
              if (!state.isPro && state.isDarkMode) {
                showProUpgradeSheet(
                  context,
                  state,
                  reason: 'Light Mode requires Closr Pro.',
                );
                return;
              }
              final newMode = state.isDarkMode ? ThemeMode.light : ThemeMode.dark;
              state.setThemeMode(newMode);
            },
          ),

          // Conversations / Chat button
          IconButton(
            key: const Key('appbar_chat_button'),
            tooltip: 'Chats & Groups',
            icon: Badge(
              key: const Key('chat_unread_badge'),
              isLabelVisible: state.totalUnreadChatCount > 0,
              backgroundColor: BesideColors.teal,
              label: Text(
                '${state.totalUnreadChatCount}',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              child: Icon(
                Icons.forum_rounded,
                color: BesideColors.textSecondary,
                size: 20,
              ),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ConversationsScreen(state: state),
                ),
              );
            },
          ),

          // Settings
          IconButton(
            key: const Key('appbar_settings_button'),
            tooltip: state.hasUnacknowledgedUpdate
                ? 'Settings & Identity (Update v${state.latestReleaseInfo?.version} available)'
                : 'Settings & Identity',
            icon: Badge(
              key: const Key('settings_update_badge'),
              isLabelVisible: state.hasUnacknowledgedUpdate,
              backgroundColor: BesideColors.teal,
              smallSize: 8,
              child: Icon(Icons.settings_rounded, color: BesideColors.textSecondary, size: 20),
            ),
            onPressed: () => setState(() => _mobileNavIndex = 3),
          ),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: _buildMobileBottomNav(state),
      body: SafeArea(
        top: false,
        bottom: true,
        child: _buildMobileTabContent(context, state, devInfo, peers),
      ),
    );
  }

  // ==========================================
  // COMPONENT: FULL-WIDTH PAIRING / DISCOVERABLE BANNER (SHOWCASE SCREEN 3)
  // ==========================================
  Widget _buildPairingActiveBanner(BuildContext context, BesideState state) {
    final mins = (_pairingWindowRemaining ~/ 60).toString().padLeft(2, '0');
    final secs = (_pairingWindowRemaining % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        gradient: BesideColors.cardGradient,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: BesideColors.verified.withValues(alpha: 0.45),
          width: 1.2,
        ),
        boxShadow: BesideColors.cardShadow,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: BesideColors.verifiedBg,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.sensors_rounded,
              color: BesideColors.verified,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: BesideColors.verified,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'PAIRING ACTIVE',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: BesideColors.verified,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'Your device is discoverable for $mins:$secs (${_pairingWindowRemaining}s)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () async {
              await state.closePairing();
              if (mounted) {
                setState(() => _pairingWindowRemaining = 0);
              }
              _pairingWindowTimer?.cancel();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: BesideColors.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BesideColors.border, width: 1),
              ),
              child: Text(
                'Cancel',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: BesideColors.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // COMPONENT: INTERACTIVE MULTI-DEVICE MOBILE RADAR HERO
  // Compact when idle; plots up to 8 live clickable peer nodes when devices are nearby.
  // ==========================================
  int _getOrbitSlotForIndex(int index) {
    const slotOrder = <int>[0, 2, 6, 3, 1, 5, 7, 4];
    return slotOrder[index % slotOrder.length];
  }

  String _shortRadarPeerName(String rawName) {
    final trimmed = rawName.trim();
    final parenIdx = trimmed.indexOf('(');
    final base = parenIdx > 0 ? trimmed.substring(0, parenIdx).trim() : trimmed;
    if (base.length <= 13) return base;
    return '${base.substring(0, 12)}…';
  }

  Widget _buildMobileOrbitingPeerNode({
    required BuildContext context,
    required DiscoveredPeerCard peer,
    required BesideState state,
    required int slotIndex,
    required double canvasWidth,
    required double canvasHeight,
  }) {
    final isTrusted = peer.isTrusted;
    // 8 balanced polar angles around the center local device node
    const anglesDeg = <double>[
      -52.0, // 0: Top-Right
      38.0,  // 1: Bottom-Right
      142.0, // 2: Bottom-Left
      -142.0,// 3: Top-Left
      -90.0, // 4: Top-Center
      0.0,   // 5: Mid-Right
      90.0,  // 6: Bottom-Center
      180.0, // 7: Mid-Left
    ];
    final angleRad = anglesDeg[slotIndex % 8] * (math.pi / 180.0);
    final rx = (canvasWidth * 0.35).clamp(80.0, math.max(80.0, (canvasWidth / 2) - 48.0));
    final ry = (canvasHeight * 0.35).clamp(54.0, math.max(54.0, (canvasHeight / 2) - 36.0));
    final cx = canvasWidth / 2 + rx * math.cos(angleRad);
    final cy = canvasHeight / 2 + ry * math.sin(angleRad);

    const nodeWidth = 86.0;
    const nodeHeight = 62.0;
    final callsign =
        '${_shortRadarPeerName(peer.deviceName)} · ${isTrusted ? "✓" : "●"}';

    return Positioned(
      left: (cx - nodeWidth / 2).clamp(4.0, math.max(4.0, canvasWidth - nodeWidth - 4.0)),
      top: (cy - nodeHeight / 2).clamp(4.0, math.max(4.0, canvasHeight - nodeHeight - 4.0)),
      width: nodeWidth,
      height: nodeHeight,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('radar_orbit_node_${peer.instanceName}'),
          borderRadius: BorderRadius.circular(14),
          hoverColor: BesideColors.hoverFill,
          onTap: () {
            HapticFeedback.selectionClick();
            if (isTrusted) {
              SendSheet.show(context, state, peer, autoPickFiles: true);
            } else {
              _showPeerActionModal(context, peer, state);
            }
          },
          onLongPress: () => _showDeviceDetailsDialog(context, peer, state),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Dual-ring circular device SVG node (matching Windows _buildOrbitingPeerBadge)
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isTrusted
                            ? BesideColors.trustedBorder
                            : BesideColors.border,
                        width: isTrusted ? 1.3 : 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: BesideColors.shadowMedium,
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: BesideColors.tile,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: DeviceSvgImage(
                          deviceType: peer.deviceType,
                          deviceName: peer.deviceName,
                          width: 21,
                          height: 21,
                        ),
                      ),
                    ),
                  ),
                  // Top-right verified / online status dot
                  Positioned(
                    right: -1,
                    top: -1,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: isTrusted
                            ? BesideColors.accent
                            : BesideColors.surfaceRaised,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: BesideColors.card,
                          width: 1.5,
                        ),
                      ),
                      child: isTrusted
                          ? Icon(
                              Icons.check_rounded,
                              size: 7,
                              color: BesideColors.accentForeground,
                            )
                          : Center(
                              child: Container(
                                width: 4.5,
                                height: 4.5,
                                decoration: BoxDecoration(
                                  color: BesideColors.accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              // Compact callsign pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: BesideColors.card.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isTrusted
                        ? BesideColors.trustedBorder
                        : BesideColors.border,
                    width: 0.8,
                  ),
                ),
                child: Text(
                  callsign,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textPrimary,
                    letterSpacing: -0.1,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroRadarSection(
    BuildContext context,
    AppDeviceInfo? info,
    BesideState state,
    List<DiscoveredPeerCard> peers,
  ) {
    final isDiscoverable = _pairingWindowRemaining > 0;
    final isScanning = state.isRefreshing || state.isDiscovering;
    final deviceName = (state.customDeviceName?.isNotEmpty == true)
        ? state.customDeviceName!
        : (info?.deviceName ?? 'Closr Device');
    final localCategory = BesideDeviceSvgs.normalizeCategory(
      state.deviceType,
      fallbackName: deviceName,
    );
    final onlinePeers = peers
        .where((p) => p.addresses.isNotEmpty || p.endpoints.isNotEmpty)
        .take(8)
        .toList();
    final hasOrbitPeers = onlinePeers.isNotEmpty;
    const radarCanvasHeight = 200.0;

    return Container(
      key: const Key('android_hero_radar_card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BesideStyles.cardDecoration(
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top Row: Tagline + Local Device Identity Pill
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PeerDiscoveryIndicator(
                      isDiscovering: state.isDiscovering,
                      isRefreshing: state.isRefreshing,
                      peerCount: onlinePeers.length,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Fast. Private. Together.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.1,
                          color: BesideColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: const Key('radar_local_device_pill'),
                borderRadius: BorderRadius.circular(999),
                onTap: () => _showDeviceIdentitySheet(context, info, state),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: BesideColors.tile,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: BesideColors.border, width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6.5,
                        height: 6.5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: state.isListening
                              ? BesideColors.accent
                              : BesideColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 130),
                        child: Text(
                          deviceName,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: BesideColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 14,
                        color: BesideColors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Adaptive Concentric Radar Canvas + Center Device Avatar + Up to 8 Orbiting Peer Nodes
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: radarCanvasHeight,
            width: double.infinity,
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
                final h = constraints.maxHeight.isFinite ? constraints.maxHeight : radarCanvasHeight;
                final avatarSize = hasOrbitPeers ? 46.0 : 54.0;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    state.refreshDiscovery();
                  },
                  onLongPress: () => _showDeviceIdentitySheet(context, info, state),
                  child: CustomPaint(
                    painter: _ShowcaseRadarPainter(
                      ringColor: BesideColors.border,
                      accentColor: BesideColors.accent,
                      isDark: BesideColors.isDark,
                      highlightSweep: isDiscoverable,
                      isScanning: isScanning,
                      peerCount: onlinePeers.length,
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Center Local Device Node - EXACT geometric center Offset(w/2, h/2)
                        Positioned(
                          left: (w - avatarSize) / 2,
                          top: (h - avatarSize) / 2,
                          width: avatarSize,
                          height: avatarSize,
                          child: Center(
                            child: BesideDeviceAvatar(
                              category: localCategory,
                              fallbackName: deviceName,
                              size: avatarSize,
                              isOnline: state.isListening,
                              isTrusted: true,
                              isHighlight: true,
                            ),
                          ),
                        ),
                        // Label placed neatly below avatar without shifting avatar's center
                        Positioned(
                          left: 16,
                          right: 16,
                          top: (h + avatarSize) / 2 + 6,
                          child: Center(
                            child: Text(
                              isDiscoverable
                                  ? 'Waiting for sender...'
                                  : (state.isRefreshing
                                      ? 'Scanning nearby...'
                                      : (hasOrbitPeers
                                          ? (state.isDiscovering ? 'Live on radar' : 'Tap to scan')
                                          : (state.isDiscovering ? 'Searching for devices...' : 'Tap to scan'))),
                              style: TextStyle(
                                fontSize: hasOrbitPeers ? 10.5 : 12.0,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                                color: BesideColors.textPrimary,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        // Live Orbiting Peer Nodes (up to 8 nearby devices)
                        for (int i = 0; i < onlinePeers.length; i++)
                          _buildMobileOrbitingPeerNode(
                            context: context,
                            peer: onlinePeers[i],
                            state: state,
                            slotIndex: _getOrbitSlotForIndex(i),
                            canvasWidth: w,
                            canvasHeight: h,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),

          // Bottom Windows-Style Radar Status Bar (_RadarEmblemPainter + count + Rescan)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: BesideColors.surfaceInput,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: BesideColors.border, width: 1),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CustomPaint(
                    painter: _RadarEmblemPainter(
                      color: hasOrbitPeers || isDiscoverable
                          ? BesideColors.accent
                          : BesideColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isDiscoverable
                            ? 'Pairing window open · Share from nearby device'
                            : (hasOrbitPeers
                                ? '${onlinePeers.length} ${onlinePeers.length == 1 ? "device" : "devices"} on radar · Tap node to share'
                                : (!state.isListening
                                    ? 'Wi-Fi offline · Connect to Wi-Fi or hotspot'
                                    : (isScanning
                                        ? (state.boundAddress != null
                                            ? 'Searching on ${state.boundAddress}...'
                                            : 'Searching nearby devices...')
                                        : 'Discovery paused · Tap to resume'))),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    state.refreshDiscovery();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: BesideColors.tile,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.refresh_rounded,
                          size: 13,
                          color: BesideColors.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Rescan',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingAndMissedRequestsCard(BuildContext context, BesideState state) {
    final queued = state.pendingIncomingTransfers;
    final expired = state.expiredIncomingTransfers;

    return Container(
      key: const Key('pending_requests_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: queued.isNotEmpty
              ? BesideColors.teal.withValues(alpha: 0.45)
              : BesideColors.amber.withValues(alpha: 0.45),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                queued.isNotEmpty ? Icons.inbox_rounded : Icons.schedule_rounded,
                size: 16,
                color: queued.isNotEmpty ? BesideColors.teal : BesideColors.amber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  queued.isNotEmpty
                      ? 'Pending Transfer Requests (${queued.length})'
                      : 'Missed Transfer Requests (${expired.length})',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
              if (expired.isNotEmpty)
                TextButton(
                  key: const Key('clear_expired_requests_button'),
                  onPressed: state.dismissExpiredTransfers,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  ),
                  child: Text(
                    'Clear Missed',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
            ],
          ),
          if (queued.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...queued.map((req) {
              final tid = req.transferId ?? '';
              final sender = req.peerDeviceName ?? 'Paired Device';
              final body = state.formatIncomingToastBody(req);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: BesideColors.borderSubtle, width: 1),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sender,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: BesideColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              body,
                              style: TextStyle(
                                fontSize: 11,
                                color: BesideColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        key: Key('pending_decline_$tid'),
                        onPressed: tid.isNotEmpty
                            ? () => state.confirmIncomingTransfer(tid, false)
                            : null,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        ),
                        child: Text(
                          'Decline',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        key: Key('pending_accept_$tid'),
                        onPressed: tid.isNotEmpty
                            ? () => state.confirmIncomingTransfer(tid, true)
                            : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryFg,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        ),
                        child: const Text(
                          'Accept',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
          if (expired.isNotEmpty) ...[
            const SizedBox(height: 6),
            ...expired.take(5).map((req) {
              final sender = req.peerDeviceName ?? 'Paired Device';
              final body = state.formatIncomingToastBody(req);
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(Icons.history_toggle_off_rounded, size: 13, color: BesideColors.amber),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Expired from $sender: $body',
                        style: TextStyle(
                          fontSize: 11,
                          color: BesideColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // MOBILE LAYOUT: RADAR + NEARBY DEVICES + SEND FILES SHOWCASE
  // ==========================================
  Widget _buildMobileLayout(BuildContext context, BesideState state,
      AppDeviceInfo? devInfo, List<DiscoveredPeerCard> peers) {
    final allVisible = state.visiblePeers(status: _selectedStatusFilter);
    final filteredPeers = _filterPeers(allVisible);
    return RefreshIndicator(
      color: BesideColors.verified,
      backgroundColor: BesideColors.surfaceRaised,
      onRefresh: () async {
        await state.refreshDiscovery();
      },
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        children: [
          // 1. Critical active banners (pairing window, active transfer dock, pending queue)
          if (_pairingWindowRemaining > 0) ...[
            _buildPairingActiveBanner(context, state),
            const SizedBox(height: 12),
          ],
          if (state.activeJob != null) ...[
            _buildActiveTransferDock(context, state, state.activeJob!),
            const SizedBox(height: 12),
          ],
          if (state.pendingIncomingTransfers.length > 1 ||
              state.expiredIncomingTransfers.isNotEmpty) ...[
            _buildPendingAndMissedRequestsCard(context, state),
            const SizedBox(height: 12),
          ],

          // 2. Showcase Concentric Radar Hero Card (Screen 1 & Screen 3)
          _buildHeroRadarSection(context, devInfo, state, allVisible),
          const SizedBox(height: 14),

          if (state.feedbackPromptEligible) ...[
            _buildFeedbackPromptCard(context, state),
            const SizedBox(height: 14),
          ],

          // 3. Unified Nearby Devices Container (Screen 1 & Screen 4)
          if (state.selectedPeerCount > 0) ...[
            _buildMultiSelectActionBar(context, state),
            const SizedBox(height: 12),
          ],
          DecoratedBox(
            decoration: BoxDecoration(
              color: BesideColors.surface,
              gradient: BesideColors.cardGradient,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: BesideColors.border, width: 1),
              boxShadow: BesideColors.cardShadow,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDiscoveryHeader(
                    context,
                    state,
                    allVisible,
                    filteredPeers.length,
                  ),
                  const SizedBox(height: 10),
                  _buildDeviceGroupPills(context, state),
                  const SizedBox(height: 10),
                  _buildDiscoverySearchAndFilters(allVisible),
                  if (allVisible.isNotEmpty || _deviceSearchQuery.isNotEmpty)
                    const SizedBox(height: 12),
                  if (allVisible.isEmpty)
                    _buildEmptyDiscoveryCard(context, state)
                  else if (filteredPeers.isEmpty)
                    _buildNoMatchingDevicesCard()
                  else
                    _buildDeviceRowList(context, filteredPeers, state),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // 4. Showcase Send Files & Direct Message Card (Screen 2)
          _buildCompactQuickSendBar(context, peers),
          const SizedBox(height: 14),

          // 5. Divided Transfer Configuration Card
          _buildDesktopQuickPanel(context, state),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildDesktopQuickPanel(BuildContext context, BesideState state) {
    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surface,
        gradient: BesideColors.cardGradient,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: BesideColors.border, width: 1),
        boxShadow: BesideColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: BesideColors.border, width: 1),
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 15,
                    color: BesideColors.verified,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Transfer Configuration',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _mobileNavIndex = 3),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'Configure',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: BesideColors.verified,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(color: BesideColors.borderSubtle, height: 1, thickness: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(
                  Icons.folder_outlined,
                  size: 16,
                  color: BesideColors.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Saved Files Location:',
                        style: TextStyle(
                          fontSize: 11,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.saveDirectory ?? 'Downloads/Closr',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(color: BesideColors.borderSubtle, height: 1, thickness: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 16,
                        color: BesideColors.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'Auto-accept (trusted):',
                          style: TextStyle(
                            fontSize: 12,
                            color: BesideColors.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: state.autoAcceptTrusted
                        ? BesideColors.verifiedBg
                        : BesideColors.amberBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: (state.autoAcceptTrusted
                              ? BesideColors.verified
                              : BesideColors.amber)
                          .withValues(alpha: 0.35),
                      width: 1,
                    ),
                  ),
                  child: Text(
                    state.autoAcceptTrusted ? 'ENABLED' : 'OFF (Prompt)',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: state.autoAcceptTrusted
                          ? BesideColors.verified
                          : BesideColors.amber,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // COMPONENT: DELIGHT-MOMENT FEEDBACK PROMPT
  // ==========================================
  Widget _buildFeedbackPromptCard(BuildContext context, BesideState state) {
    if (_feedbackSubmittedLocally) {
      return Container(
        key: const Key('feedback_submitted_success_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: BesideColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Thank you for your feedback! Closr is built for you.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: BesideColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const Key('feedback_prompt_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xfffbbf24).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.star_rounded, size: 16, color: Color(0xfffbbf24)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Enjoying Closr?',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
              IconButton(
                key: const Key('dismiss_feedback_prompt_button'),
                icon: Icon(Icons.close_rounded, size: 18, color: BesideColors.textSecondary),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                tooltip: 'Dismiss',
                onPressed: () => state.dismissFeedback(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${state.successfulTransfersCount} transfers completed! How is your experience so far?',
            style: TextStyle(
              fontSize: 11.5,
              color: BesideColors.textSecondary,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 12),

          // Star Rating Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: List.generate(5, (index) {
              final starIndex = index + 1;
              final isFilled = starIndex <= _feedbackSelectedRating;
              return InkWell(
                key: Key('feedback_star_$starIndex'),
                borderRadius: BorderRadius.circular(20),
                onTap: () {
                  setState(() {
                    _feedbackSelectedRating = starIndex;
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.all(6.0),
                  child: Icon(
                    isFilled ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: isFilled ? const Color(0xfffbbf24) : BesideColors.textSecondary,
                    size: 28,
                  ),
                ),
              );
            }),
          ),

          // Rating >= 4: Delight flow
          if (_feedbackSelectedRating >= 4) ...[
            const SizedBox(height: 12),
            Text(
              'Thank you! Would you mind supporting Closr with a quick review?',
              style: TextStyle(fontSize: 12, color: BesideColors.textPrimary, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('feedback_sourceforge_button'),
                    onPressed: () async {
                      await PlatformService.openUrl('${BesideVersion.sourceforgeUrl}/reviews/new');
                      await state.submitFeedback(
                        rating: _feedbackSelectedRating,
                        reviewText: 'Reviewed on SourceForge',
                      );
                      setState(() {
                        _feedbackSubmittedLocally = true;
                      });
                    },
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: const Color(0xffee5f00).withValues(alpha: 0.6)),
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                          'assets/platforms/sourceforge.png',
                          width: 14,
                          height: 14,
                          fit: BoxFit.contain,
                          errorBuilder: (ctx, err, stack) => const Icon(Icons.open_in_new_rounded, size: 14),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'SourceForge',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: BesideColors.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    key: const Key('feedback_website_button'),
                    onPressed: () {
                      setState(() {
                        _feedbackShowQuoteInput = !_feedbackShowQuoteInput;
                      });
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: BesideColors.teal,
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(
                      _feedbackShowQuoteInput ? 'Hide Quote' : 'Share Quote',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),

            if (_feedbackShowQuoteInput) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('feedback_quote_input'),
                controller: _feedbackCommentController,
                maxLines: 2,
                maxLength: 240,
                style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'What do you love most about Closr? (optional)',
                  hintStyle: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  counterText: '',
                  filled: true,
                  fillColor: BesideColors.surfaceInput,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: BesideColors.borderSubtle)),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const Key('feedback_author_input'),
                controller: _feedbackAuthorController,
                maxLength: 30,
                style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Your name or handle (optional)',
                  hintStyle: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  counterText: '',
                  filled: true,
                  fillColor: BesideColors.surfaceInput,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: BesideColors.borderSubtle)),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('feedback_submit_quote_button'),
                  onPressed: _feedbackIsSubmitting
                      ? null
                      : () async {
                          setState(() => _feedbackIsSubmitting = true);
                          await state.submitFeedback(
                            rating: _feedbackSelectedRating,
                            reviewText: _feedbackCommentController.text,
                            authorName: _feedbackAuthorController.text,
                            allowWebsiteDisplay: true,
                          );
                          setState(() {
                            _feedbackIsSubmitting = false;
                            _feedbackSubmittedLocally = true;
                          });
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.teal,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: _feedbackIsSubmitting
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Submit to Website', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
              ),
            ],
          ] else if (_feedbackSelectedRating >= 1 && _feedbackSelectedRating <= 3) ...[
            // Rating 1-3: Constructive feedback flow
            const SizedBox(height: 12),
            Text(
              'How can we make Closr better for you?',
              style: TextStyle(fontSize: 12, color: BesideColors.textPrimary, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('feedback_comment_input'),
              controller: _feedbackCommentController,
              maxLines: 2,
              maxLength: 500,
              style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Tell us what could be improved or fixed...',
                hintStyle: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                counterText: '',
                filled: true,
                fillColor: BesideColors.surfaceInput,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: BesideColors.borderSubtle)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('feedback_submit_comment_button'),
                onPressed: _feedbackIsSubmitting
                    ? null
                    : () async {
                        setState(() => _feedbackIsSubmitting = true);
                        await state.submitFeedback(
                          rating: _feedbackSelectedRating,
                          reviewText: _feedbackCommentController.text,
                          allowWebsiteDisplay: false,
                        );
                        setState(() {
                          _feedbackIsSubmitting = false;
                          _feedbackSubmittedLocally = true;
                        });
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: BesideColors.teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: _feedbackIsSubmitting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Send Feedback', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // DEVICE IDENTITY & SECURITY MODAL SHEET
  // ==========================================
  void _showDeviceIdentitySheet(
      BuildContext context, AppDeviceInfo? info, BesideState state) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final deviceName = info?.deviceName ?? 'Closr Device';
        final isListening = state.isListening;
        final fingerprint = info?.fingerprint ?? '';

        final mediaQuery = MediaQuery.of(ctx);
        final bottomSafe = mediaQuery.padding.bottom;

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 540,
              maxHeight: mediaQuery.size.height * 0.88,
            ),
            child: Container(
              margin: EdgeInsets.fromLTRB(14, 12, 14, bottomSafe > 0 ? bottomSafe + 8 : 16),
              padding: const EdgeInsets.only(top: 20, left: 20, right: 20, bottom: 24),
              decoration: BoxDecoration(
                color: BesideColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: BesideColors.border, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Device Identity Header (matching Windows my-device.png)
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: BesideColors.tile,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: BesideColors.border, width: 1),
                          ),
                          child: Center(
                            child: DeviceSvgImage(
                              deviceType: state.deviceType,
                              deviceName: deviceName,
                              width: 34,
                              height: 34,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                deviceName,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: BesideColors.surfaceRaised,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: BesideColors.border,
                                    width: 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: isListening
                                            ? BesideColors.accent
                                            : BesideColors.textMuted,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      isListening ? 'LISTENING' : 'OFFLINE',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.7,
                                        color: isListening
                                            ? BesideColors.textPrimary
                                            : BesideColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => safePopRoute(ctx),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          color: BesideColors.textSecondary,
                          tooltip: 'Close',
                          style: IconButton.styleFrom(
                            backgroundColor: BesideColors.tile,
                            padding: const EdgeInsets.all(6),
                            minimumSize: const Size(32, 32),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                // Network & Listener Section
                Text(
                  'NETWORK & LISTENER',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                    color: BesideColors.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: BesideColors.border, width: 1),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Local Address',
                            style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                state.boundAddress ?? 'Not bound',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                              if (state.boundAddress != null &&
                                  state.boundAddress!.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                IconButton(
                                  key: const Key('my_device_copy_ip_button'),
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 26,
                                    minHeight: 26,
                                  ),
                                  icon: Icon(
                                    Icons.copy_rounded,
                                    size: 14,
                                    color: BesideColors.textSecondary,
                                  ),
                                  tooltip: 'Copy IP Address',
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: state.boundAddress!),
                                    );
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'IP Address (${state.boundAddress}) copied to clipboard',
                                        ),
                                        duration: const Duration(seconds: 2),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Security Protocol',
                            style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                          ),
                          Text(
                            'TLS 1.3 · Mutual Auth',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.verified,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Cryptographic Fingerprint (SPKI) Section
                Text(
                  'CRYPTOGRAPHIC IDENTITY (SPKI)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                    color: BesideColors.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceInput,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: BesideColors.borderSubtle, width: 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.fingerprint_rounded, size: 16, color: BesideColors.textSecondary),
                          SizedBox(width: 8),
                          Text(
                            'SHA-256 Public Key Hash',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SelectableText(
                        fingerprint.isNotEmpty ? fingerprint : 'No fingerprint generated yet',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.5,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _SpkiFingerprintSnippet(
                        fingerprint: fingerprint,
                        onViewDetails: () {},
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Nearby devices pin this cryptographic fingerprint to establish encrypted direct P2P connections without central servers.',
                  style: TextStyle(fontSize: 11, color: BesideColors.textMuted, height: 1.4),
                ),
                const SizedBox(height: 20),

                // Quick Security Actions
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          if (!safePopRoute(ctx)) return;
                          TrustedDevicesSheet.show(context, state);
                        },
                        icon: const Icon(Icons.verified_user_rounded, size: 15),
                        label: Text('Trusted (${state.trustedPeers.length})'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.surfaceRaised,
                          foregroundColor: BesideColors.textPrimary,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          if (!safePopRoute(ctx)) return;
                          await state.openPairing(durationSecs: 60);
                          _startPairingWindowTimer(60);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(
                                content: Text('Pairing window open for 60 seconds'),
                                duration: Duration(seconds: 3),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.lock_open_rounded, size: 15),
                        label: const Text('Open Pairing'),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: BesideColors.amber, width: 1),
                          foregroundColor: BesideColors.amber,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  },
);
  }





  // ==========================================
  // HERO CONTENT: NEARBY DEVICES FULL-WIDTH ROW LIST
  // ==========================================
  Widget _buildDeviceRowList(
      BuildContext context, List<DiscoveredPeerCard> peers, BesideState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10, left: 2, right: 2),
          child: Row(
            children: [
              Icon(Icons.touch_app_rounded, size: 14, color: BesideColors.teal),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Tap any device to send or pair directly',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        ...List.generate(peers.length, (index) {
          return _buildDeviceRowCard(context, peers[index], state, index);
        }),
      ],
    );
  }

  String _getReadableDeviceType(DiscoveredPeerCard peer) {
    final cat = peerCategory(peer);
    if (cat != 'unknown') {
      switch (cat) {
        case 'phone':
          return 'Phone';
        case 'tablet':
          return 'Tablet';
        case 'laptop':
          return 'Laptop';
        case 'desktop':
          return 'Desktop';
      }
    }
    final nameCat = _getDeviceCategory(peer.deviceName);
    switch (nameCat) {
      case 'phone':
        return 'Phone';
      case 'tablet':
        return 'Tablet';
      case 'laptop':
        return 'Laptop';
      case 'desktop':
        return 'Desktop';
      default:
        return 'Device';
    }
  }

  String? _getPeerPlatform(DiscoveredPeerCard peer) {
    final lower = peer.deviceName.toLowerCase();
    if (lower.contains('windows') || lower.contains('pc') || lower.contains('surface')) {
      return 'Windows';
    }
    if (lower.contains('mac') || lower.contains('macbook') || lower.contains('imac') || lower.contains('apple')) {
      return 'macOS';
    }
    if (lower.contains('android') || lower.contains('pixel') || lower.contains('galaxy') || lower.contains('redmi') || lower.contains('xiaomi') || lower.contains('samsung') || lower.contains('oneplus')) {
      return 'Android';
    }
    if (lower.contains('iphone') || lower.contains('ipad') || lower.contains('ios')) {
      return 'iOS';
    }
    if (lower.contains('linux') || lower.contains('ubuntu') || lower.contains('fedora') || lower.contains('debian')) {
      return 'Linux';
    }
    return null;
  }

  String _buildSecondaryDeviceDescription(DiscoveredPeerCard peer) {
    final isOnline = peer.addresses.isNotEmpty || peer.endpoints.isNotEmpty;
    final type = _getReadableDeviceType(peer);
    final platform = _getPeerPlatform(peer);
    final addr = peer.addresses.isNotEmpty ? peer.addresses.first : '';

    final typeAndPlatform = platform != null ? '$type · $platform' : type;

    if (!isOnline) {
      return '$typeAndPlatform · Offline';
    }
    if (addr.isNotEmpty) {
      return '$typeAndPlatform · $addr';
    }
    return typeAndPlatform;
  }

  Widget _buildDeviceTypeBadge({
    required DiscoveredPeerCard peer,
    required int index,
    bool isOnline = true,
  }) {
    return BesideDeviceAvatar(
      category: peerCategory(peer),
      fallbackName: peer.deviceName,
      size: 46,
      isOnline: isOnline,
      isTrusted: peer.isTrusted,
    );
  }

  Widget _buildDeviceRowCard(
      BuildContext context, DiscoveredPeerCard peer, BesideState state, int index) {
    final isTrusted = peer.isTrusted;
    final isOnline = peer.addresses.isNotEmpty || peer.endpoints.isNotEmpty;
    final secondaryDesc = _buildSecondaryDeviceDescription(peer);
    final isSelectionActive = _isMultiSelectMode || state.selectedPeerCount > 0;
    final isSelected = state.isPeerSelected(peer.fingerprint);

    void toggleSelection() {
      if (!isTrusted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Pair with ${peer.deviceName} first to enable multi-send'),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
      final err = state.togglePeerSelection(peer);
      if (err == 'BESIDE_PRO_REQUIRED') {
        showProUpgradeSheet(context, state);
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isSelectionActive && isSelected
            ? BesideColors.teal.withValues(alpha: 0.10)
            : BesideColors.surfaceRaised,
        gradient: isSelectionActive && isSelected ? null : BesideColors.raisedTileGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isSelectionActive && isSelected
              ? BesideColors.teal
              : (isTrusted
                  ? BesideColors.verified.withValues(alpha: BesideColors.isDark ? 0.38 : 0.5)
                  : BesideColors.border),
          width: (isSelectionActive && isSelected) ? 1.5 : (isTrusted ? 1.3 : 1.0),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: BesideColors.isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          hoverColor: BesideColors.hoverFill,
          onTap: () {
            if (isSelectionActive) {
              toggleSelection();
              return;
            }
            if (isTrusted) {
              ChatScreen.show(context, state, peer);
            } else {
              _showPeerActionModal(context, peer, state);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                if (isSelectionActive) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: toggleSelection,
                      child: Icon(
                        !isTrusted
                            ? Icons.lock_outline_rounded
                            : (isSelected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded),
                        size: 22,
                        color: !isTrusted
                            ? BesideColors.textMuted
                            : (isSelected ? BesideColors.teal : BesideColors.textSecondary),
                      ),
                    ),
                  ),
                ],
                // 1. Prominent Vector Device Type Emblem Badge with Live Beacon
                _buildDeviceTypeBadge(peer: peer, index: index, isOnline: isOnline),
                const SizedBox(width: 14),

                // 2. Device Name (Most Prominent) & Secondary Text (Type, Platform, Connection)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Prominent Device Name + Verified Check
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              peer.deviceName,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: isOnline
                                    ? BesideColors.textPrimary
                                    : BesideColors.textSecondary,
                                letterSpacing: -0.2,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isTrusted && isOnline) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: 'Paired device',
                              child: Icon(
                                Icons.verified_rounded,
                                size: 15,
                                color: BesideColors.verified,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),

                      // Secondary Text: Readable Device Type · Platform · Endpoint + Signal Bars
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              secondaryDesc,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: isOnline ? BesideColors.textSecondary : BesideColors.textMuted,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _SignalBars(
                            color: isOnline
                                ? BesideColors.textSecondary
                                : BesideColors.textMuted,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // 3. Actions: High-contrast off-white Pair / Send pill button from Showcase
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isOnline)
                      OutlinedButton(
                        onPressed: () => _showDeviceDetailsDialog(context, peer, state),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BesideColors.textSecondary,
                          side: BorderSide(color: BesideColors.borderSubtle),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        child: const Text('Details'),
                      )
                    else if (!isTrusted)
                      FilledButton.icon(
                        key: Key('peer_card_pair_button_${peer.instanceName}'),
                        onPressed: () => PairingSheet.showOutgoing(context, state, peer),
                        icon: const Icon(Icons.link_rounded, size: 15),
                        label: const Text('Pair'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryFg,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                          ),
                          elevation: 0,
                        ),
                      )
                    else
                      FilledButton.icon(
                        key: Key('peer_card_send_button_${peer.instanceName}'),
                        onPressed: () => SendSheet.show(context, state, peer, autoPickFiles: true),
                        icon: const Icon(Icons.send_rounded, size: 14),
                        label: const Text('Send'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryFg,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                          ),
                          elevation: 0,
                        ),
                      ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: Icon(Icons.more_vert_rounded, size: 18, color: BesideColors.textSecondary),
                      tooltip: 'Device Options',
                      onPressed: () => _showPeerActionModal(context, peer, state),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Showcase Screen 2 Send Files & Direct Message Card
  Widget _buildCompactQuickSendBar(
      BuildContext context, List<DiscoveredPeerCard> peers) {
    return Container(
      key: const Key('showcase_send_files_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        gradient: BesideColors.cardGradient,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: BesideColors.border, width: 1),
        boxShadow: BesideColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Header: Paper plane icon + Quick Share
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: BesideColors.verifiedBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.send_rounded,
                  size: 16,
                  color: BesideColors.verified,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Quick Share',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => _showConnectByIpDialog(context, widget.state),
                icon: Icon(Icons.lan_outlined, size: 14, color: BesideColors.textSecondary),
                label: Text(
                  'Manual IP',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textSecondary,
                  ),
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Browse Dropzone Area (Showcase Screen 2)
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              hoverColor: BesideColors.hoverFill,
              onTap: () => _onDropzoneSend(context, false),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceInput,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: BesideColors.border, width: 1.2),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        shape: BoxShape.circle,
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Icon(
                        Icons.cloud_upload_outlined,
                        size: 20,
                        color: BesideColors.verified,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Drop files or folders here, or tap to browse',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 4 Category Icon Buttons Row (Files, Media, Folders, More)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildShowcaseCategoryTile(
                          icon: Icons.description_outlined,
                          label: 'Files',
                          onTap: () => _onDropzoneSend(context, false),
                        ),
                        _buildShowcaseCategoryTile(
                          icon: Icons.image_outlined,
                          label: 'Media',
                          onTap: () => _onDropzoneSend(context, false),
                        ),
                        _buildShowcaseCategoryTile(
                          icon: Icons.folder_open_rounded,
                          label: 'Folders',
                          onTap: () => _onDropzoneSend(context, true),
                        ),
                        _buildShowcaseCategoryTile(
                          icon: Icons.more_horiz_rounded,
                          label: 'More',
                          onTap: () => _onDropzoneSend(context, false),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Primary Off-White Pill CTA Button + Secondary Folder Button
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: () => _onDropzoneSend(context, false),
                  icon: Icon(
                    Icons.send_rounded,
                    size: 15,
                    color: BesideColors.buttonPrimaryFg,
                  ),
                  label: Text(
                    'Send Files',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.buttonPrimaryFg,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.buttonPrimary,
                    foregroundColor: BesideColors.buttonPrimaryFg,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: () => _onDropzoneSend(context, true),
                  icon: Icon(
                    Icons.folder_open_rounded,
                    size: 15,
                    color: BesideColors.textPrimary,
                  ),
                  label: Text(
                    'Send Folder',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: BesideColors.surfaceRaised,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: BesideColors.border, width: 1),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Full-Width Dark Card Row: Send Direct Message (Showcase Screen 2)
          Material(
            color: BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              hoverColor: BesideColors.hoverFill,
              onTap: () => _onDropzoneSendMessage(context, peers),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: BesideColors.border, width: 1),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: BesideColors.verified,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Send Direct Message',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: BesideColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShowcaseCategoryTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      hoverColor: BesideColors.hoverFill,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: BesideColors.tile,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: BesideColors.border, width: 1),
              ),
              child: Icon(icon, size: 18, color: BesideColors.textPrimary),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: BesideColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPeerActionModal(
      BuildContext context, DiscoveredPeerCard peer, BesideState state) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final mediaQuery = MediaQuery.of(ctx);
        final bottomSafe = mediaQuery.padding.bottom;

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              margin: EdgeInsets.fromLTRB(14, 12, 14, bottomSafe > 0 ? bottomSafe + 8 : 16),
              decoration: BoxDecoration(
                color: BesideColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: BesideColors.borderSubtle, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header with peer info and close button
                      Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: BesideColors.tile,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: BesideColors.borderSubtle, width: 1),
                                ),
                                child: Center(
                                  child: DeviceSvgImage(
                                    deviceType: peer.deviceType,
                                    deviceName: peer.deviceName,
                                    width: 26,
                                    height: 26,
                                  ),
                                ),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 11,
                                  height: 11,
                                  decoration: BoxDecoration(
                                    color: BesideColors.verified,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: BesideColors.surface, width: 2),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        peer.deviceName,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: BesideColors.textPrimary,
                                          letterSpacing: -0.2,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (peer.isTrusted) ...[
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.verified_rounded,
                                        size: 15,
                                        color: BesideColors.verified,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _buildSecondaryDeviceDescription(peer),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: BesideColors.textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => safePopRoute(ctx),
                            icon: const Icon(Icons.close_rounded, size: 18),
                            color: BesideColors.textSecondary,
                            tooltip: 'Close',
                            style: IconButton.styleFrom(
                              backgroundColor: BesideColors.tile,
                              padding: const EdgeInsets.all(6),
                              minimumSize: const Size(32, 32),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Divider(color: BesideColors.borderSubtle, height: 1, thickness: 1),
                      const SizedBox(height: 14),
                      // Actions list
                      _buildModalActionTile(
                        icon: Icons.file_upload_outlined,
                        iconColor: BesideColors.verified,
                        iconBg: BesideColors.verifiedBg,
                        title: 'Send Files',
                        subtitle: 'Pick one or more files to transfer',
                        onTap: () {
                          if (!safePopRoute(ctx)) return;
                          SendSheet.show(context, state, peer, autoPickFiles: true);
                        },
                      ),
                      _buildModalActionTile(
                        icon: Icons.folder_open_rounded,
                        iconColor: BesideColors.textPrimary,
                        iconBg: BesideColors.tile,
                        title: 'Send Folder',
                        subtitle: 'Pick an entire directory hierarchy',
                        onTap: () {
                          if (!safePopRoute(ctx)) return;
                          SendSheet.show(context, state, peer, autoPickFolder: true);
                        },
                      ),
                      _buildModalActionTile(
                        icon: Icons.chat_bubble_outline_rounded,
                        iconColor: BesideColors.teal,
                        iconBg: BesideColors.tealSoft,
                        title: 'Chat & History',
                        subtitle: 'Conversation, messages and shared files',
                        onTap: () {
                          if (!safePopRoute(ctx)) return;
                          ChatScreen.show(context, state, peer);
                        },
                      ),
                      if (!peer.isTrusted)
                        _buildModalActionTile(
                          icon: Icons.link_rounded,
                          iconColor: BesideColors.amber,
                          iconBg: BesideColors.amberBg,
                          title: 'Pair Device (Trust Permanently)',
                          subtitle: 'Verify SAS digits to enable auto-accept',
                          isAccent: true,
                          onTap: () {
                            if (!safePopRoute(ctx)) return;
                            PairingSheet.showOutgoing(context, state, peer);
                          },
                        )
                      else
                        _buildModalActionTile(
                          icon: Icons.sync_lock_rounded,
                          iconColor: BesideColors.teal,
                          iconBg: BesideColors.tealSoft,
                          title: 'Re-Pair Device',
                          subtitle: 'Re-verify 8-digit SAS if pairing was lost on the other device. Preserves current trust until confirmed.',
                          onTap: () {
                            if (!safePopRoute(ctx)) return;
                            PairingSheet.showOutgoing(context, state, peer);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildModalActionTile({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isAccent = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isAccent ? BesideColors.amber.withValues(alpha: 0.3) : BesideColors.borderSubtle,
          width: 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          splashColor: iconColor.withValues(alpha: 0.12),
          highlightColor: iconColor.withValues(alpha: 0.06),
          hoverColor: BesideColors.hoverFill,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: BesideColors.border, width: 1),
                  ),
                  child: Icon(icon, color: iconColor, size: 19),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isAccent ? BesideColors.amber : BesideColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: isAccent ? BesideColors.amber : BesideColors.textSecondary,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // COMPONENT: DISCOVERY HEADER & PEERS (SHOWCASE SCREEN 1 & SCREEN 4)
  // ==========================================
  Widget _buildDiscoveryHeader(
      BuildContext context, BesideState state, List<DiscoveredPeerCard> peers,
      [int? filteredCount]) {
    final countLabel = (filteredCount != null && filteredCount != peers.length)
        ? '$filteredCount of ${peers.length}'
        : '${peers.length}';

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Row(
            children: [
              Icon(Icons.sensors_rounded, size: 18, color: BesideColors.verified),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Nearby Devices ($countLabel)',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    letterSpacing: -0.2,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
              if (state.isDiscovering || state.isRefreshing) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: BesideColors.verified,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              onPressed: () {
                if (state.isDiscovering) {
                  state.stopDiscovery();
                } else {
                  state.startDiscovery();
                }
              },
              icon: Icon(
                state.isDiscovering
                    ? Icons.pause_circle_outline
                    : Icons.play_circle_outline,
                size: 15,
                color: BesideColors.textSecondary,
              ),
              label: Text(
                state.isDiscovering ? 'Pause' : 'Resume',
                style: TextStyle(fontSize: 11.5, color: BesideColors.textSecondary),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
            ),
            IconButton(
              icon: Icon(
                _isMultiSelectMode ? Icons.checklist_rounded : Icons.checklist_rtl_rounded,
                size: 19,
                color: _isMultiSelectMode ? BesideColors.teal : BesideColors.textSecondary,
              ),
              tooltip: _isMultiSelectMode ? 'Exit Selection Mode' : 'Select Multiple Devices',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  _isMultiSelectMode = !_isMultiSelectMode;
                  if (!_isMultiSelectMode) {
                    state.clearPeerSelection();
                  }
                });
              },
            ),
            IconButton(
              icon: state.isRefreshing
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: BesideColors.verified,
                      ),
                    )
                  : Icon(Icons.refresh_rounded, size: 18, color: BesideColors.textSecondary),
              tooltip: 'Reload / Refresh Discovery',
              visualDensity: VisualDensity.compact,
              onPressed: state.isRefreshing ? null : () => state.refreshDiscovery(),
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // DISCOVERY SEARCH & FILTER CONTROLS (MOUSE-FRIENDLY, ZERO HORIZONTAL SCROLL)
  // ==========================================
  Widget _buildDiscoverySearchAndFilters(List<DiscoveredPeerCard> allPeers) {
    if (allPeers.isEmpty && _deviceSearchQuery.isEmpty) {
      return const SizedBox.shrink();
    }

    final hasActiveFilter = _selectedStatusFilter != DeviceStatusFilter.nearby ||
        _selectedTypeFilter != DeviceTypeFilter.all ||
        _deviceSearchQuery.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Search Bar + Inline Reset Action (keeps status tabs 100% full-width)
        Row(
          children: [
            Expanded(
              child: Container(
                height: 40,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceInput,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _deviceSearchFocusNode.hasFocus
                        ? BesideColors.accent
                        : BesideColors.borderSubtle,
                    width: 1.2,
                  ),
                ),
                child: TextField(
                  key: const Key('home_device_search_input'),
                  controller: _deviceSearchController,
                  focusNode: _deviceSearchFocusNode,
                  onChanged: (val) {
                    setState(() {
                      _deviceSearchQuery = val;
                    });
                  },
                  style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                  cursorColor: BesideColors.teal,
                  decoration: BesideStyles.borderlessInputDecoration(
                    hintText: 'Search by device name, IP, or type...',
                    hintStyle: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                    prefixIcon: Icon(Icons.search_rounded, size: 18, color: BesideColors.textSecondary),
                    suffixIcon: _deviceSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.close_rounded, size: 16, color: BesideColors.textMuted),
                            tooltip: 'Clear search',
                            onPressed: () {
                              _deviceSearchController.clear();
                              setState(() {
                                _deviceSearchQuery = '';
                              });
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  ),
                ),
              ),
            ),
            if (hasActiveFilter) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: 'Reset all filters to defaults',
                child: Material(
                  color: BesideColors.tealSoft,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const Key('discovery_filter_reset_button'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      _deviceSearchController.clear();
                      setState(() {
                        _deviceSearchQuery = '';
                        _selectedTypeFilter = DeviceTypeFilter.all;
                        _selectedStatusFilter = DeviceStatusFilter.nearby;
                      });
                    },
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: BesideColors.teal.withValues(alpha: 0.45),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.restart_alt_rounded, size: 15, color: BesideColors.teal),
                          const SizedBox(width: 5),
                          Text(
                            'Reset',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: BesideColors.teal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),

        // 2. Full-Width Status Segment Tabs (Nearby, Paired, Unpaired — never truncated)
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: _buildStatusTab(
                  label: 'Nearby',
                  status: DeviceStatusFilter.nearby,
                  count: countForStatus(allPeers, DeviceStatusFilter.nearby, type: _selectedTypeFilter),
                  icon: Icons.radar_rounded,
                ),
              ),
              const SizedBox(width: 3),
              Expanded(
                child: _buildStatusTab(
                  label: 'Paired',
                  status: DeviceStatusFilter.paired,
                  count: countForStatus(allPeers, DeviceStatusFilter.paired, type: _selectedTypeFilter),
                  icon: Icons.verified_rounded,
                ),
              ),
              const SizedBox(width: 3),
              Expanded(
                child: _buildStatusTab(
                  label: 'Unpaired',
                  status: DeviceStatusFilter.notPaired,
                  count: countForStatus(allPeers, DeviceStatusFilter.notPaired, type: _selectedTypeFilter),
                  icon: Icons.link_rounded,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 3. Wrapping Device Type Filter Pills (no horizontal scroll needed)
        Wrap(
          key: const Key('device_type_filter_wrap'),
          spacing: 6,
          runSpacing: 6,
          children: [
            _buildTypeFilterChip(
              label: 'All',
              type: DeviceTypeFilter.all,
              count: countForType(allPeers, DeviceTypeFilter.all, status: _selectedStatusFilter),
              icon: Icons.devices_rounded,
            ),
            _buildTypeFilterChip(
              label: 'Phones',
              type: DeviceTypeFilter.phone,
              count: countForType(allPeers, DeviceTypeFilter.phone, status: _selectedStatusFilter),
              icon: Icons.phone_android_rounded,
            ),
            _buildTypeFilterChip(
              label: 'Laptops',
              type: DeviceTypeFilter.laptop,
              count: countForType(allPeers, DeviceTypeFilter.laptop, status: _selectedStatusFilter),
              icon: Icons.laptop_chromebook_rounded,
            ),
            _buildTypeFilterChip(
              label: 'Desktops',
              type: DeviceTypeFilter.desktop,
              count: countForType(allPeers, DeviceTypeFilter.desktop, status: _selectedStatusFilter),
              icon: Icons.desktop_windows_rounded,
            ),
            _buildTypeFilterChip(
              label: 'Tablets',
              type: DeviceTypeFilter.tablet,
              count: countForType(allPeers, DeviceTypeFilter.tablet, status: _selectedStatusFilter),
              icon: Icons.tablet_android_rounded,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatusTab({
    required String label,
    required DeviceStatusFilter status,
    required int count,
    required IconData icon,
  }) {
    final isSelected = _selectedStatusFilter == status;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('status_filter_tab_${status.name}'),
        onTap: () {
          setState(() {
            _selectedStatusFilter = status;
          });
        },
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? BesideColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: isSelected
                ? Border.all(color: BesideColors.teal.withValues(alpha: 0.35), width: 1)
                : null,
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: BesideColors.isDark ? 0.25 : 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? BesideColors.teal.withValues(alpha: 0.18)
                            : BesideColors.surface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected ? BesideColors.teal : BesideColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTypeFilterChip({
    required String label,
    required DeviceTypeFilter type,
    required int count,
    required IconData icon,
  }) {
    final isSelected = _selectedTypeFilter == type;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('type_filter_chip_${type.name}'),
        onTap: () {
          setState(() {
            _selectedTypeFilter = type;
          });
        },
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? BesideColors.teal.withValues(alpha: 0.16)
                : BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? BesideColors.teal : BesideColors.borderSubtle,
              width: isSelected ? 1.3 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13.5,
                color: isSelected ? BesideColors.teal : BesideColors.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                count > 0 ? '$label ($count)' : label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? BesideColors.teal : BesideColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoMatchingDevicesCard() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BesideColors.border, width: 1),
      ),
      child: Column(
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 34,
            color: BesideColors.textMuted.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 10),
          Text(
            'No matching devices',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: BesideColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _deviceSearchQuery.isNotEmpty
                ? 'No devices match "$_deviceSearchQuery". Try a different name or IP.'
                : 'No devices found matching the selected filter.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              _deviceSearchController.clear();
              setState(() {
                _deviceSearchQuery = '';
                _selectedTypeFilter = DeviceTypeFilter.all;
                _selectedStatusFilter = DeviceStatusFilter.nearby;
              });
            },
            icon: const Icon(Icons.clear_all_rounded, size: 14),
            label: const Text('Clear Filters', style: TextStyle(fontSize: 11)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              side: BorderSide(color: BesideColors.border, width: 1),
            ),
          ),
        ],
      ),
    );
  }

  List<DiscoveredPeerCard> _filterPeers(List<DiscoveredPeerCard> peers) {
    return applyDeviceFilters(
      peers,
      type: _selectedTypeFilter,
      status: _selectedStatusFilter,
      query: _deviceSearchQuery,
    );


  }

  Widget _buildEmptyDiscoveryCard(BuildContext context, BesideState state) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BesideColors.border, width: 1),
      ),
      child: Column(
        children: [
          Icon(
            Icons.radar_rounded,
            size: 38,
            color: BesideColors.textMuted.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            'Scanning for nearby devices...',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
              color: BesideColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Devices must be on the same Wi-Fi network with Closr open and active.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
          ),
          const SizedBox(height: 14),

          // Tip card: AP isolation
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: BesideColors.amberBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BesideColors.amber.withValues(alpha: 0.35), width: 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: BesideColors.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'If some devices are missing, your router may block Wi-Fi device-to-device multicast (AP Isolation). Use "Connect by IP" below as a workaround.',
                    style: TextStyle(fontSize: 10.5, color: BesideColors.amber, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              // Rescan button
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: state.isRefreshing ? null : () => state.refreshDiscovery(),
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Rescan'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    side: BorderSide(color: BesideColors.border, width: 1),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // Connect by IP button
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _showConnectByIpDialog(context, state),
                  icon: const Icon(Icons.lan_outlined, size: 15),
                  label: const Text('Connect by IP'),
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.surfaceRaised,
                    foregroundColor: BesideColors.textPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    side: BorderSide(color: BesideColors.border, width: 1),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showConnectByIpDialog(BuildContext context, BesideState state) {
    final ipController = TextEditingController();
    final portController = TextEditingController(text: '61734');
    final formKey = GlobalKey<FormState>();
    bool isConnecting = false;

    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: BesideColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: BesideColors.border, width: 1.5),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            title: Row(
              children: [
                Icon(Icons.lan_outlined, size: 20, color: BesideColors.textSecondary),
                SizedBox(width: 10),
                Text(
                  'Connect by IP Address',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                ),
              ],
            ),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter the IP address shown on the target device (e.g. 192.168.1.50). Use this when auto-discovery fails due to router AP Isolation.',
                    style: TextStyle(fontSize: 11.5, color: BesideColors.textSecondary, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: ipController,
                    autofocus: true,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: BesideColors.textPrimary),
                    cursorColor: BesideColors.textPrimary,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'IP Address',
                      labelStyle: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                      hintText: '192.168.1.50',
                      hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 12, color: BesideColors.textMuted),
                      prefixIcon: Icon(Icons.router_rounded, size: 17, color: BesideColors.textSecondary),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.textSecondary, width: 1.5),
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.danger),
                      ),
                      focusedErrorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.danger, width: 1.5),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) return 'Enter an IP address';
                      // basic format check
                      final parts = val.trim().split('.');
                      if (parts.length != 4) return 'Enter a valid IPv4 address';
                      for (final p in parts) {
                        final n = int.tryParse(p);
                        if (n == null || n < 0 || n > 255) return 'Invalid IP address';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: portController,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: BesideColors.textPrimary),
                    cursorColor: BesideColors.textPrimary,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Port',
                      labelStyle: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                      hintText: '61734',
                      hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 12, color: BesideColors.textMuted),
                      prefixIcon: Icon(Icons.electrical_services_rounded, size: 17, color: BesideColors.textSecondary),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: BesideColors.textSecondary, width: 1.5),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) return 'Enter a port';
                      final n = int.tryParse(val.trim());
                      if (n == null || n < 1 || n > 65535) return 'Invalid port (1-65535)';
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lightbulb_outline_rounded, size: 13, color: BesideColors.textMuted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Find the IP on the target device: it appears below the device name in the status bar. Default port is 61734.',
                            style: TextStyle(fontSize: 10, color: BesideColors.textMuted, height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => safePopRoute(ctx),
                child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
              ),
              FilledButton.icon(
                icon: isConnecting
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white),
                      )
                    : const Icon(Icons.arrow_forward_rounded, size: 16),
                label: Text(isConnecting ? 'Probing...' : 'Connect'),
                style: FilledButton.styleFrom(
                  backgroundColor: BesideColors.accent,
                  foregroundColor: BesideColors.accentForeground,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                ),
                onPressed: isConnecting ? null : () async {
                  if (!formKey.currentState!.validate()) return;
                  setDialogState(() => isConnecting = true);
                  final ip = ipController.text.trim();
                  final port = int.parse(portController.text.trim());
                  if (!safePopRoute(ctx)) return;

                  // Inject the manually-typed device as a synthetic peer card
                  // so the user can send files immediately without mDNS
                  final syntheticPeer = DiscoveredPeerCard(
                    instanceName: 'manual-$ip-$port',
                    deviceName: '$ip (Manual)',
                    fingerprint: '0' * 64,
                    addresses: [ip],
                    port: port,
                    pairingOpen: false,
                    isTrusted: false,
                    deviceType: 'unknown',
                    endpoints: ['$ip:$port'],
                  );
                  state.injectManualPeer(syntheticPeer);

                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Added $ip:$port — tap the device card to pair or send files'),
                        duration: const Duration(seconds: 4),
                        action: SnackBarAction(
                          label: 'Dismiss',
                          textColor: BesideColors.textPrimary,
                          onPressed: () {},
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }


  void _showDeviceDetailsDialog(
      BuildContext context, DiscoveredPeerCard peer, BesideState state) {
    final isOnline = peer.addresses.isNotEmpty || peer.endpoints.isNotEmpty;
    final endpointList = peer.endpoints.isNotEmpty
        ? peer.endpoints
        : (peer.addresses.isNotEmpty
            ? peer.addresses.map((a) => '$a:${peer.port}').toList()
            : <String>[]);

    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.border, width: 1.5),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: BesideColors.tile,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BesideColors.borderSubtle, width: 1),
              ),
              child: Center(
                child: DeviceSvgImage(
                  deviceType: peer.deviceType,
                  deviceName: peer.deviceName,
                  width: 22,
                  height: 22,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    peer.deviceName,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: isOnline ? BesideColors.emerald : BesideColors.textMuted,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        !isOnline
                            ? 'Offline'
                            : (peer.isTrusted ? 'Online • Paired' : 'Online • Unpaired'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: isOnline ? BesideColors.textSecondary : BesideColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.close_rounded, size: 18, color: BesideColors.textSecondary),
              tooltip: 'Close',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => safePopRoute(ctx),
            ),
          ],
        ),
        content: Container(
          decoration: BoxDecoration(
            color: BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDetailRow('Device Type', _getReadableDeviceType(peer)),
              Divider(height: 16, thickness: 1, color: BesideColors.borderSubtle),
              _buildDetailRow(
                'Endpoints',
                endpointList.isNotEmpty ? endpointList.join('\n') : 'None (offline)',
              ),
              Divider(height: 16, thickness: 1, color: BesideColors.borderSubtle),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _buildDetailRow(
                      'Security Fingerprint (SHA-256 SPKI)',
                      peer.fingerprint,
                      isMonospace: true,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.copy_rounded, size: 14, color: BesideColors.textMuted),
                    tooltip: 'Copy Fingerprint',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: peer.fingerprint));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Fingerprint copied to clipboard'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          Row(
            children: [
              if (peer.isTrusted) ...[
                OutlinedButton.icon(
                  key: const Key('device_details_unpair_button'),
                  icon: Icon(Icons.link_off_rounded, size: 15, color: BesideColors.danger),
                  label: Text(
                    'Unpair',
                    style: TextStyle(
                      color: BesideColors.danger,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: BesideColors.danger.withValues(alpha: 0.08),
                    side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.35)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    if (!safePopRoute(ctx)) return;
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (confirmCtx) => AlertDialog(
                        backgroundColor: BesideColors.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: BesideColors.border, width: 1),
                        ),
                        title: Text(
                          'Revoke Trust for ${peer.deviceName}?',
                          style: TextStyle(
                            color: BesideColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        content: Text(
                          'Are you sure you want to unpair "${peer.deviceName}"? This will require pairing again.',
                          style: TextStyle(
                            color: BesideColors.textSecondary,
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                        actions: [
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BesideColors.textSecondary,
                              side: BorderSide(color: BesideColors.border),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => safePopRoute(confirmCtx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: BesideColors.danger,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => safePopRoute(confirmCtx, true),
                            child: const Text('Unpair', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      await state.revokeDevice(peer.fingerprint);
                    }
                  },
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              if (isOnline && peer.isTrusted) ...[
                FilledButton.icon(
                  key: const Key('device_details_chat_button'),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 14),
                  label: const Text('Chat', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.buttonPrimary,
                    foregroundColor: BesideColors.buttonPrimaryForeground,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    safePopRoute(ctx);
                    ChatScreen.show(context, state, peer);
                  },
                ),
                const SizedBox(width: 8),
              ] else if (isOnline && !peer.isTrusted) ...[
                FilledButton.icon(
                  key: const Key('device_details_pair_button'),
                  icon: const Icon(Icons.link_rounded, size: 14),
                  label: const Text('Pair', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.buttonPrimary,
                    foregroundColor: BesideColors.buttonPrimaryForeground,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    safePopRoute(ctx);
                    PairingSheet.showOutgoing(context, state, peer);
                  },
                ),
                const SizedBox(width: 8),
              ],
              OutlinedButton(
                key: const Key('device_details_close_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: BesideColors.textPrimary,
                  backgroundColor: BesideColors.tile,
                  side: BorderSide(color: BesideColors.border, width: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => safePopRoute(ctx),
                child: const Text('Close', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {bool isMonospace = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: TextStyle(
            fontSize: 11.5,
            fontFamily: isMonospace ? 'monospace' : null,
            color: BesideColors.textPrimary,
          ),
        ),
      ],
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1073741824) {
      return '${(bytes / 1048576).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1073741824).toStringAsFixed(2)} GB';
  }

  Widget _buildActiveTransferDock(
      BuildContext context, BesideState state, ActiveTransferJob job) {
    final activeJobs = state.activeJobsList;
    final isMultiJob = activeJobs.length > 1 || job.sessionId != null;
    final isDone = isMultiJob
        ? (activeJobs.isNotEmpty && activeJobs.every((j) => j.status == TransferJobStatus.completed))
        : job.status == TransferJobStatus.completed;
    final isFailed = isMultiJob
        ? (activeJobs.isNotEmpty && activeJobs.every((j) => j.status == TransferJobStatus.failed))
        : job.status == TransferJobStatus.failed;
    final isCancelled = !isDone && !isFailed && (isMultiJob ? activeJobs.every((j) => j.status == TransferJobStatus.cancelled) : job.status == TransferJobStatus.cancelled);
    final isSending = job.direction == TransferDirection.sending;
    final progress = isMultiJob
        ? (activeJobs.isEmpty ? 0.0 : activeJobs.fold<double>(0.0, (s, j) => s + j.progress) / activeJobs.length)
        : job.progress;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (isMultiJob && job.sessionId != null) {
            MultiPeerTransferSheet.show(context, state, sessionId: job.sessionId);
          } else if (!job.isActive) {
            state.dismissActiveJob();
          } else if (isSending) {
            final peers = state.discoveredPeers;
            final peer = peers.firstWhere(
              (p) => p.fingerprint == job.peerFingerprint,
              orElse: () => DiscoveredPeerCard(
                instanceName: job.peerName,
                deviceName: job.peerName,
                fingerprint: job.peerFingerprint,
                addresses: const [],
                port: 0,
                pairingOpen: false,
                isTrusted: false,
                deviceType: 'unknown',
                endpoints: const [],
              ),
            );
            SendSheet.show(context, state, peer);
          }
        },
        child: Container(
          decoration: BoxDecoration(
            color: BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDone
                  ? BesideColors.verified.withValues(alpha: 0.5)
                  : (isFailed
                      ? BesideColors.danger.withValues(alpha: 0.5)
                      : BesideColors.border),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: isDone
                          ? BesideColors.verifiedBg
                          : (isFailed
                              ? BesideColors.dangerBg
                              : BesideColors.surfaceInput),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isDone
                          ? Icons.check_circle_rounded
                          : (isFailed
                              ? Icons.error_outline_rounded
                              : (isCancelled
                                  ? Icons.cancel_outlined
                                  : (isSending
                                      ? Icons.arrow_upward_rounded
                                      : Icons.arrow_downward_rounded))),
                      color: isDone
                          ? BesideColors.verified
                          : (isFailed
                              ? BesideColors.danger
                              : (isCancelled
                                  ? BesideColors.amber
                                  : BesideColors.textPrimary)),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                isMultiJob
                                    ? (isDone
                                        ? 'Multi-Device Transfer Complete'
                                        : 'Sharing with ${activeJobs.length} devices')
                                    : (isDone
                                        ? 'Transfer Complete'
                                        : (isFailed
                                            ? (job.isTrustRejection ? 'Trust Rejected' : 'Transfer Failed')
                                            : (isSending
                                                ? 'Sending to ${job.peerName}'
                                                : 'Receiving from ${job.peerName}'))),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: BesideColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (job.isActive) ...[
                              Text(
                                '${(progress * 100).toStringAsFixed(0)}%',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                              if (job.speedMbps > 0) ...[
                                const SizedBox(width: 8),
                                Text(
                                  '${job.speedMbps.toStringAsFixed(1)} MB/s',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: BesideColors.verified,
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isMultiJob
                              ? (activeJobs.isEmpty
                                  ? 'All transfers completed'
                                  : '${activeJobs.where((j) => j.status == TransferJobStatus.completed).length}/${activeJobs.length} delivered')
                              : (isDone
                                  ? (job.message ?? 'All files transferred')
                                  : (isFailed
                                      ? (job.isTrustRejection
                                          ? '${job.peerName} may have removed you. Re-pairing required.'
                                          : (job.error ?? 'Encountered error'))
                                      : '${job.currentFileName.isNotEmpty ? job.currentFileName : job.title} (${_formatBytes(job.bytesTransferred)} / ${_formatBytes(job.totalBytes)})')),
                          style: TextStyle(
                            fontSize: 11,
                            color: isFailed && job.isTrustRejection ? BesideColors.danger : BesideColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isFailed && job.isTrustRejection) ...[
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: BesideColors.buttonPrimary,
                        foregroundColor: BesideColors.buttonPrimaryForeground,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.sync_lock_rounded, size: 14),
                      label: const Text('Re-Pair', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      onPressed: () {
                        state.dismissActiveJob();
                        final peers = state.discoveredPeers;
                        final peer = peers.firstWhere(
                          (p) => p.fingerprint == job.peerFingerprint,
                          orElse: () => DiscoveredPeerCard(
                            instanceName: job.peerName,
                            deviceName: job.peerName,
                            fingerprint: job.peerFingerprint,
                            addresses: const [],
                            port: 0,
                            pairingOpen: false,
                            isTrusted: false,
                            deviceType: 'unknown',
                            endpoints: const [],
                          ),
                        );
                        PairingSheet.showOutgoing(context, state, peer);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (job.isActive)
                    IconButton(
                      tooltip: 'Cancel Transfer',
                      icon: Icon(Icons.close_rounded,
                          color: BesideColors.danger, size: 20),
                      onPressed: () => state.cancelActiveTransfer(job.id),
                    )
                  else
                    IconButton(
                      tooltip: 'Dismiss',
                      icon: Icon(Icons.close_rounded,
                          color: BesideColors.textSecondary, size: 18),
                      onPressed: () => state.dismissActiveJob(),
                    ),
                ],
              ),
              if (job.isActive) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress > 0 ? progress : null,
                    minHeight: 4,
                    backgroundColor: BesideColors.border,
                    color: BesideColors.verified,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // MOBILE TAB CONTENT SWITCHER
  // ==========================================
  Widget _buildMobileTabContent(
    BuildContext context,
    BesideState state,
    AppDeviceInfo? devInfo,
    List<DiscoveredPeerCard> peers,
  ) {
    switch (_mobileNavIndex) {
      case 1:
        return HistorySheet(state: state, isInline: true);
      case 2:
        return TrustedDevicesSheet(state: state, isInline: true);
      case 3:
        return SettingsSheet(state: state, isInline: true);
      case 0:
      default:
        return _buildMobileLayout(context, state, devInfo, peers);
    }
  }

  // ==========================================
  // MOBILE BOTTOM NAVIGATION TAB BAR
  // ==========================================
  Widget _buildMobileBottomNav(BesideState state) {
    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surface,
        border: Border(
          top: BorderSide(
            color: BesideColors.border,
            width: 1,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: BesideColors.isDark ? 0.35 : 0.06),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              _buildBottomNavItem(
                index: 0,
                label: 'Home',
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
              ),
              _buildBottomNavItem(
                index: 1,
                label: 'Activity',
                icon: Icons.access_time_rounded,
                selectedIcon: Icons.access_time_filled_rounded,
                badgeCount: state.history.length,
              ),
              _buildBottomNavItem(
                index: 2,
                label: 'Trusted',
                icon: Icons.verified_user_outlined,
                selectedIcon: Icons.verified_user_rounded,
                badgeCount: state.trustedPeers.length,
              ),
              _buildBottomNavItem(
                index: 3,
                label: 'Settings',
                icon: Icons.settings_outlined,
                selectedIcon: Icons.settings_rounded,
                showDotBadge: state.hasUnacknowledgedUpdate,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomNavItem({
    required int index,
    required String label,
    required IconData icon,
    required IconData selectedIcon,
    int? badgeCount,
    bool showDotBadge = false,
  }) {
    final isSelected = _mobileNavIndex == index;
    final activeColor = BesideColors.verified;
    final inactiveColor = BesideColors.textMuted;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: BesideColors.hoverFill,
          onTap: () {
            if (_mobileNavIndex != index) {
              HapticFeedback.selectionClick();
              setState(() => _mobileNavIndex = index);
              if (index == 0) {
                widget.state.refreshDiscovery();
              }
            }
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Top glowing indicator pill
              Container(
                width: 20,
                height: 3,
                margin: const EdgeInsets.only(bottom: 2),
                decoration: BoxDecoration(
                  color: isSelected ? activeColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: activeColor.withValues(alpha: 0.5),
                            blurRadius: 6,
                            offset: const Offset(0, 1),
                          )
                        ]
                      : null,
                ),
              ),

              // Icon with badge
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    isSelected ? selectedIcon : icon,
                    size: 22,
                    color: isSelected ? activeColor : inactiveColor,
                  ),
                  if (badgeCount != null && badgeCount > 0)
                    Positioned(
                      top: -4,
                      right: -8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: isSelected ? activeColor : BesideColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? BesideColors.canvas : BesideColors.borderSubtle,
                            width: 1,
                          ),
                        ),
                        constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: isSelected ? BesideColors.buttonPrimaryFg : BesideColors.textSecondary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else if (showDotBadge)
                    Positioned(
                      top: -2,
                      right: -4,
                      child: Container(
                        key: const Key('mobile_settings_update_dot'),
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: BesideColors.verified,
                          shape: BoxShape.circle,
                          border: Border.all(color: BesideColors.surface, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),

              // Label
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.2,
                  color: isSelected ? activeColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==========================================
// SHOWCASE CONCENTRIC RADAR PAINTER (radar.png & Showcase style)
// ==========================================
class _ShowcaseRadarPainter extends CustomPainter {
  final Color ringColor;
  final Color accentColor;
  final bool isDark;
  final bool highlightSweep;
  final bool isScanning;
  final int peerCount;

  const _ShowcaseRadarPainter({
    required this.ringColor,
    required this.accentColor,
    required this.isDark,
    required this.highlightSweep,
    this.isScanning = false,
    required this.peerCount,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) * 0.48;

    final ringPaint = Paint()
      ..color = ringColor.withValues(alpha: isDark ? 0.34 : 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final faintRingPaint = Paint()
      ..color = ringColor.withValues(alpha: isDark ? 0.18 : 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // 1. 5 Concentric Circular Orbit Rings (matching Windows radar.png)
    final r1 = maxRadius * 0.28;
    final r2 = maxRadius * 0.46;
    final r3 = maxRadius * 0.64;
    final r4 = maxRadius * 0.82;
    final r5 = maxRadius * 0.98;

    canvas.drawCircle(center, r1, faintRingPaint);
    canvas.drawCircle(center, r2, ringPaint);
    canvas.drawCircle(center, r3, faintRingPaint);
    canvas.drawCircle(center, r4, ringPaint);
    canvas.drawCircle(center, r5, faintRingPaint);

    // 2. Subtle soft ambient radial glow behind the center node
    if (isDark) {
      final glowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            highlightSweep || (isScanning && peerCount == 0)
                ? accentColor.withValues(alpha: 0.16)
                : const Color(0x14FFFFFF),
            const Color(0x06FFFFFF),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: r3 * 1.15));
      canvas.drawCircle(center, r3 * 1.15, glowPaint);
    }

    // 3. Highlighted emerald arc when pairing window is open (Showcase Screen 3)
    if (highlightSweep) {
      final arcRadius = r4;
      final arcPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: arcRadius),
        -math.pi * 0.35,
        math.pi * 0.65,
        false,
        arcPaint,
      );
    } else if (isScanning && peerCount == 0) {
      // Active scan ring indicator when searching
      final scanRingPaint = Paint()
        ..color = accentColor.withValues(alpha: isDark ? 0.45 : 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawCircle(center, r2, scanRingPaint);

      final scanArcPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r4),
        -math.pi * 0.25,
        math.pi * 0.5,
        false,
        scanArcPaint,
      );
    }

    // 4. Subtle celestial orbit dots on rings (matching Windows radar.png)
    final dotPaint = Paint()
      ..color = ringColor.withValues(alpha: isDark ? 0.65 : 0.6)
      ..style = PaintingStyle.fill;
    final activeDotPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;

    void drawOrbitDot(double radius, double angleRad, double dotRadius, bool isActive) {
      final x = center.dx + radius * math.cos(angleRad);
      final y = center.dy + radius * math.sin(angleRad);
      canvas.drawCircle(Offset(x, y), dotRadius, isActive ? activeDotPaint : dotPaint);
    }

    drawOrbitDot(r4, -math.pi * 0.15, 2.4, peerCount > 0);
    drawOrbitDot(r4, math.pi * 0.85, 2.4, peerCount > 1);
    drawOrbitDot(r3, math.pi * 0.40, 2.0, peerCount > 2);
    drawOrbitDot(r5, -math.pi * 0.70, 2.4, peerCount > 3);
    drawOrbitDot(r5, math.pi * 0.10, 2.0, peerCount > 4);
  }

  @override
  bool shouldRepaint(covariant _ShowcaseRadarPainter oldDelegate) {
    return oldDelegate.ringColor != ringColor ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.isDark != isDark ||
        oldDelegate.highlightSweep != highlightSweep ||
        oldDelegate.isScanning != isScanning ||
        oldDelegate.peerCount != peerCount;
  }
}

// ==========================================
// RADAR SIGNAL BARS (device.png style)
// ==========================================
class _SignalBars extends StatelessWidget {
  final Color color;

  const _SignalBars({required this.color});

  @override
  Widget build(BuildContext context) {
    // 4 ascending signal strength bars (cellular / wifi indicator from device.png)
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _buildBar(3.5),
        const SizedBox(width: 1.5),
        _buildBar(6.5),
        const SizedBox(width: 1.5),
        _buildBar(9.5),
        const SizedBox(width: 1.5),
        _buildBar(12.5),
      ],
    );
  }

  Widget _buildBar(double height) {
    return Container(
      width: 2.2,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(1.0),
      ),
    );
  }
}

// ==========================================
// RADAR TARGET EMBLEM PAINTER (device-count.png style)
// ==========================================
class _RadarEmblemPainter extends CustomPainter {
  final Color color;

  const _RadarEmblemPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paintStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;

    final paintDot = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Center dot
    canvas.drawCircle(center, 2.0, paintDot);

    // Inner circle
    canvas.drawCircle(center, 6.0, paintStroke);

    // Middle circle
    canvas.drawCircle(center, 10.0, paintStroke);

    // Outer broken arc ring (4 quadrants with gaps)
    final sweep = math.pi * 0.40;
    final gap = math.pi * 0.10;
    for (int i = 0; i < 4; i++) {
      final startAngle = i * (sweep + gap) + gap / 2;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 14.0),
        startAngle,
        sweep,
        false,
        paintStroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RadarEmblemPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _PeerDiscoveryIndicator extends StatefulWidget {
  final bool isDiscovering;
  final bool isRefreshing;
  final int peerCount;

  const _PeerDiscoveryIndicator({
    required this.isDiscovering,
    required this.isRefreshing,
    required this.peerCount,
  });

  @override
  State<_PeerDiscoveryIndicator> createState() => _PeerDiscoveryIndicatorState();
}

class _PeerDiscoveryIndicatorState extends State<_PeerDiscoveryIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rippleController;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _opacityAnimation;

  @override
  void initState() {
    super.initState();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 2.2).animate(
      CurvedAnimation(parent: _rippleController, curve: Curves.easeOut),
    );
    _opacityAnimation = Tween<double>(begin: 0.6, end: 0.0).animate(
      CurvedAnimation(parent: _rippleController, curve: Curves.easeOut),
    );
  }

  @override
  void didUpdateWidget(covariant _PeerDiscoveryIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isDiscovering &&
        !widget.isRefreshing &&
        widget.peerCount != oldWidget.peerCount &&
        oldWidget.peerCount >= 0) {
      _rippleController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _rippleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isRefreshing) {
      return SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(
          strokeWidth: 1.5,
          color: BesideColors.accent,
        ),
      );
    }

    if (!widget.isDiscovering) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      width: 16,
      height: 16,
      child: Center(
        child: AnimatedBuilder(
          animation: _rippleController,
          builder: (context, child) {
            final isAnimating = _rippleController.isAnimating;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (isAnimating)
                  Transform.scale(
                    scale: _scaleAnimation.value,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: BesideColors.emerald.withValues(alpha: _opacityAnimation.value),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                child!,
              ],
            );
          },
          child: Container(
            key: const Key('discovery_status_dot'),
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: BesideColors.emerald,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}


class _SpkiFingerprintSnippet extends StatefulWidget {
  final String fingerprint;
  final VoidCallback onViewDetails;

  const _SpkiFingerprintSnippet({
    required this.fingerprint,
    required this.onViewDetails,
  });

  @override
  State<_SpkiFingerprintSnippet> createState() => _SpkiFingerprintSnippetState();
}

class _SpkiFingerprintSnippetState extends State<_SpkiFingerprintSnippet> {
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _copyFingerprint() {
    if (widget.fingerprint.isEmpty) return;
    Clipboard.setData(ClipboardData(text: widget.fingerprint));
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded, size: 16, color: BesideColors.verified),
            const SizedBox(width: 8),
            const Text('Device SPKI fingerprint copied to clipboard'),
          ],
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: BesideColors.surfaceRaised,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fp = widget.fingerprint;
    final snippet = fp.length > 24
        ? '${fp.substring(0, 14)}...${fp.substring(fp.length - 8)}'
        : fp;

    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surfaceInput,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _copied
              ? BesideColors.verified.withValues(alpha: 0.6)
              : BesideColors.borderSubtle,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          // Left: Clickable fingerprint snippet (opens details modal)
          Expanded(
            child: Tooltip(
              message: 'View full device identity & QR code',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(9)),
                  onTap: widget.onViewDetails,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Row(
                      children: [
                        Icon(Icons.fingerprint_rounded, size: 14, color: BesideColors.teal),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'SPKI: $snippet',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: BesideColors.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Divider
          Container(
            width: 1,
            height: 18,
            color: BesideColors.borderSubtle,
          ),

          // Right: Dedicated, reactive copy button
          Tooltip(
            message: _copied ? 'Copied!' : 'Copy SPKI fingerprint',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('spki_copy_button'),
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(9)),
                onTap: _copyFingerprint,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _copied
                        ? Row(
                            key: const ValueKey('spki_copied_state'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_rounded, size: 13, color: BesideColors.verified),
                              const SizedBox(width: 4),
                              Text(
                                'Copied',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.verified,
                                ),
                              ),
                            ],
                          )
                        : Icon(
                            Icons.copy_rounded,
                            key: const ValueKey('spki_idle_state'),
                            size: 13,
                            color: BesideColors.textSecondary,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
