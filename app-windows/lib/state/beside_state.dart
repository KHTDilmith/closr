import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import '../theme/beside_theme.dart';
import '../models/history_item.dart';
import '../models/chat_message.dart';
import '../models/device_filters.dart';
import '../models/rebind_decision.dart';
import '../models/device_group.dart';
import '../platform/network_change_monitor.dart';
import '../platform/platform_service.dart';
import '../platform/store_license_service.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../services/call_controller.dart';
import '../update/update_service.dart';
import '../constants.dart';
import '../version.dart';
import 'config_migration.dart';

enum TransferDirection { sending, receiving }

enum TransferJobStatus {
  queued,
  connecting,
  waitingApproval,
  transferring,
  completed,
  declined,
  failed,
  cancelled,
}

class ActiveTransferJob {
  final String id;
  final String? sessionId;
  final TransferDirection direction;
  final String peerName;
  final String peerFingerprint;
  final String? peerAddr;
  final rust_api.DiscoveredPeerCard? peerCard;
  final String title;
  final bool isBatch;
  final int totalFiles;
  int currentFileIndex;
  String currentFileName;
  int bytesTransferred;
  int totalBytes;
  double speedMbps;
  TransferJobStatus status;
  String? message;
  String? error;
  final bool isTextMessage;
  String? textMessageContent;
  final DateTime startTime;

  List<rust_api.AppBatchSendItem> batchItems;
  List<rust_api.AppSnapshottedBatchItem> snapshottedItems;
  List<String> failedFiles;
  List<String> modifiedFilesWarning;

  ActiveTransferJob({
    required this.id,
    this.sessionId,
    required this.direction,
    required this.peerName,
    required this.peerFingerprint,
    this.peerAddr,
    this.peerCard,
    required this.title,
    this.isBatch = false,
    this.totalFiles = 1,
    this.currentFileIndex = 1,
    this.currentFileName = '',
    this.bytesTransferred = 0,
    this.totalBytes = 0,
    this.speedMbps = 0.0,
    this.status = TransferJobStatus.connecting,
    this.message,
    this.error,
    this.isTextMessage = false,
    this.textMessageContent,
    DateTime? startTime,
    List<rust_api.AppBatchSendItem>? batchItems,
    List<rust_api.AppSnapshottedBatchItem>? snapshottedItems,
    List<String>? failedFiles,
    List<String>? modifiedFilesWarning,
  })  : startTime = startTime ?? DateTime.now(),
        batchItems = batchItems ?? const [],
        snapshottedItems = snapshottedItems ?? const [],
        failedFiles = failedFiles ?? const [],
        modifiedFilesWarning = modifiedFilesWarning ?? const [];

  double get progress =>
      totalBytes > 0 ? (bytesTransferred / totalBytes).clamp(0.0, 1.0) : 0.0;

  bool get isActive =>
      status == TransferJobStatus.queued ||
      status == TransferJobStatus.connecting ||
      status == TransferJobStatus.waitingApproval ||
      status == TransferJobStatus.transferring;

  bool get isTrustRejection =>
      error?.contains('PEER_TRUST_REJECTED') ?? false;

  bool get isProRequired =>
      error?.contains('BESIDE_PRO_REQUIRED') ?? false;
}

/// Final outcome of an incoming transfer, kept after the live [ActiveTransferJob]
/// is auto-dismissed so dialogs never fall back to a stale "0%" progress view.
class ReceiveOutcome {
  final TransferJobStatus status;
  final int totalBytes;
  final String? message;
  final String? error;

  const ReceiveOutcome({
    required this.status,
    this.totalBytes = 0,
    this.message,
    this.error,
  });
}

class ReceivedTextMessage {
  final String transferId;
  final String senderName;
  final String senderFingerprint;
  final String content;
  final DateTime timestamp;
  final bool isTrusted;

  ReceivedTextMessage({
    required this.transferId,
    required this.senderName,
    required this.senderFingerprint,
    required this.content,
    required this.timestamp,
    required this.isTrusted,
  });
}

enum LicenseSyncResult {
  valid,
  deactivated,
  networkError,
  offlineCertOnly,
}

class PeerEndpointCacheEntry {
  final String fingerprint;
  final String deviceName;
  final List<String> addresses;
  final int port;
  final List<String> endpoints;
  final String deviceType;
  final DateTime lastSeen;

  PeerEndpointCacheEntry({
    required this.fingerprint,
    required this.deviceName,
    required this.addresses,
    required this.port,
    required this.endpoints,
    required this.deviceType,
    required this.lastSeen,
  });

  factory PeerEndpointCacheEntry.fromJson(Map<String, dynamic> json) {
    return PeerEndpointCacheEntry(
      fingerprint: json['fingerprint'] as String? ?? '',
      deviceName: json['deviceName'] as String? ?? 'Closr Device',
      addresses: (json['addresses'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
      port: (json['port'] as num?)?.toInt() ?? 0,
      endpoints: (json['endpoints'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
      deviceType: json['deviceType'] as String? ?? 'unknown',
      lastSeen: DateTime.tryParse(json['lastSeen'] as String? ?? '') ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'deviceName': deviceName,
    'addresses': addresses,
    'port': port,
    'endpoints': endpoints,
    'deviceType': deviceType,
    'lastSeen': lastSeen.toIso8601String(),
  };
}

class BlockedPeerEntry {
  final String fingerprint;
  final String deviceName;
  final DateTime blockedAt;

  BlockedPeerEntry({
    required this.fingerprint,
    required this.deviceName,
    DateTime? blockedAt,
  }) : blockedAt = blockedAt ?? DateTime.now();

  factory BlockedPeerEntry.fromJson(Map<String, dynamic> json) {
    return BlockedPeerEntry(
      fingerprint: (json['fingerprint'] as String? ?? '').trim().toLowerCase(),
      deviceName: json['deviceName'] as String? ?? 'Blocked Device',
      blockedAt: DateTime.tryParse(json['blockedAt'] as String? ?? '') ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'deviceName': deviceName,
    'blockedAt': blockedAt.toIso8601String(),
  };
}

class BesideState extends ChangeNotifier {
  static const int freeMaxFileSizeBytes = BesideConstants.freeMaxFileSizeBytes;
  static const int freeMaxFilesPerTransfer = BesideConstants.freeMaxFilesPerTransfer;
  static const int freeMaxTextChars = BesideConstants.freeMaxTextChars;
  static const int freeMaxTrustedDevices = BesideConstants.freeMaxTrustedDevices;
  static const String defaultLicenseServerUrl = BesideConstants.defaultLicenseServerUrl;

  final bool? _isStoreDistributionOverride;

  BesideState({bool? isStoreDistribution})
      : _isStoreDistributionOverride = isStoreDistribution;

  bool get isStoreDistribution =>
      _isStoreDistributionOverride ?? BesideConstants.isStoreDistribution;

  rust_api.AppDeviceInfo? _deviceInfo;
  rust_api.AppLicenseInfo? _licenseInfo;
  StoreEntitlementState _storeEntitlementState = StoreEntitlementState.unknown;
  String? _storeLicenseErrorMessage;
  bool _storePurchaseInProgress = false;
  String _licenseServerUrl = defaultLicenseServerUrl;
  bool _proDeactivatedOnPurpose = false;
  int _lastValidatedAt = 0;
  Timer? _licenseSyncTimer;
  String? _configDir;
  String? _saveDirectory;
  bool _autoAcceptTrusted = false;

  bool _isDiscovering = false;
  bool _isListening = false;
  bool _isReceivingPaused = false;
  String? _boundAddress;
  int? _listenerPort;
  bool _backgroundVisibility = false;
  bool _startWithWindows = false;
  bool _startupConsentAsked = false;
  bool _trayHintShown = false;
  bool _explorerContextMenu = true;
  bool _autoCopyReceivedText = false;
  bool _hideMessagePreviews = true;
  bool _initialized = false;
  String? _initError;

  String? get initError => _initError;
  bool get hasInitError => _initError != null;

  @visibleForTesting
  void setInitErrorForTesting(String? error) {
    _initError = error;
    notifyListeners();
  }

  // Update checker state (GitHub Releases)
  UpdateService _updateService = UpdateService();
  bool _checkUpdatesAutomatically = true;
  bool _includePreReleases = false;
  DateTime? _lastUpdateCheckAt;
  DateTime? _updateRateLimitResetAt;
  String? _updateEtag;
  String? _skippedUpdateVersion;
  ReleaseInfo? _latestReleaseInfo;
  UpdateCheckStatus _updateCheckStatus = UpdateCheckStatus.idle;
  String _updateStatusMessage = '';
  bool _updatePromptDismissedForSession = false;
  bool _manualUpdatePromptPending = false;

  /// Devices found by mDNS, keyed by their persistent fingerprint (the device identity).
  /// Never keyed by display name, IP, or mDNS instance name.
  final Map<String, rust_api.DiscoveredPeerCard> _peers = {};

  /// Fingerprints of discovered peers pending re-confirmation after discovery reset/restart.
  final Set<String> _unconfirmedPeerFingerprints = {};
  Timer? _unconfirmedPeerSweepTimer;

  /// Grace window for unconfirmed peers before removal (zero-flicker reconciliation).
  static const Duration unconfirmedPeerGraceDuration = Duration(seconds: 6);

  @visibleForTesting
  Set<String> get unconfirmedPeerFingerprintsForTesting =>
      Set.unmodifiable(_unconfirmedPeerFingerprints);

  void _markExistingPeersUnconfirmed() {
    _unconfirmedPeerSweepTimer?.cancel();
    if (_peers.isNotEmpty) {
      _unconfirmedPeerFingerprints.addAll(_peers.keys);
      _startUnconfirmedPeerSweepTimer();
    }
  }

  void _startUnconfirmedPeerSweepTimer([Duration grace = unconfirmedPeerGraceDuration]) {
    _unconfirmedPeerSweepTimer?.cancel();
    if (_unconfirmedPeerFingerprints.isEmpty) return;
    _unconfirmedPeerSweepTimer = Timer(grace, () {
      if (_unconfirmedPeerFingerprints.isEmpty) return;
      final candidatesToProbe = <rust_api.DiscoveredPeerCard>[];
      var changed = false;
      for (final fp in _unconfirmedPeerFingerprints) {
        final removed = _peers.remove(fp);
        if (removed != null) {
          changed = true;
          candidatesToProbe.add(removed);
        }
      }
      _unconfirmedPeerFingerprints.clear();
      if (changed) {
        notifyListeners();
        for (final removed in candidatesToProbe) {
          unawaited(_fallbackToManualIfReachable(removed));
        }
      }
    });
  }

  /// Devices the user connected to by IP (no mDNS advertisement). Keyed by
  /// `manual:<ip>:<port>` until their identity is learned from pairing, then by fingerprint.
  final Map<String, rust_api.DiscoveredPeerCard> _manualPeers = {};
  bool _isRefreshing = false;
  List<rust_api.TrustedPeer> _trustedPeers = [];

  StreamSubscription<rust_api.DiscoveryEvent>? _discoverySub;
  StreamSubscription<rust_api.ListenerEvent>? _listenerSub;

  // Active incoming requests & pending/expired transfer queues
  rust_api.ListenerEvent? _activeIncomingPairing;
  final List<rust_api.ListenerEvent> _pendingIncomingTransfers = [];
  final List<rust_api.ListenerEvent> _expiredIncomingTransfers = [];
  final Map<String, Timer> _pendingTransferTimers = {};
  final Map<String, String> _receivedTextByTransferId = {};
  final Map<String, ReceiveOutcome> _receiveOutcomes = {};
  final Map<String, String> _msgIdToTransferId = {};
  final Map<String, String> _transferIdToMsgId = {};

  /// Returns the recorded final outcome for an incoming transfer, if any.
  ReceiveOutcome? receiveOutcomeFor(String? transferId) =>
      transferId == null ? null : _receiveOutcomes[transferId];

  /// True while the incoming request is still awaiting an Accept/Decline decision.
  bool isIncomingTransferPending(String? transferId) =>
      transferId != null &&
      _pendingIncomingTransfers.any((e) => e.transferId == transferId);

  final List<String> _resolvedIncomingIds = [];
  final Set<String> _dismissedCompletionDialogIds = {};

  /// True once a queued request has been answered (from any surface) or expired.
  bool wasIncomingTransferResolved(String? transferId) =>
      transferId != null && _resolvedIncomingIds.contains(transferId);

  /// True once the user acted on the completion toast (`Open`, `Open folder`, `Copy`),
  /// so any open in-app completion dialog for that transfer can close automatically.
  bool isCompletionDialogDismissed(String? transferId) =>
      transferId != null && _dismissedCompletionDialogIds.contains(transferId);

  void _addDismissedCompletionDialogId(String id) {
    if (id.isEmpty) return;
    _dismissedCompletionDialogIds.remove(id);
    _dismissedCompletionDialogIds.add(id);
    while (_dismissedCompletionDialogIds.length >
        BesideConstants.maxDismissedCompletionDialogIds) {
      _dismissedCompletionDialogIds.remove(_dismissedCompletionDialogIds.first);
    }
  }

  void _markCompletionDialogDismissed(String? transferId) {
    if (transferId != null && transferId.isNotEmpty) {
      _addDismissedCompletionDialogId(transferId);
      final job = _activeJobs[transferId];
      if (job != null && !job.isActive) {
        dismissActiveJob(transferId);
      } else if (activeJob?.id == transferId && !(activeJob?.isActive ?? false)) {
        dismissActiveJob(transferId);
      }
    } else {
      if (activeJob != null && !activeJob!.isActive) {
        _addDismissedCompletionDialogId(activeJob!.id);
        dismissActiveJob(activeJob!.id);
      }
      if (_receiveOutcomes.isNotEmpty) {
        _addDismissedCompletionDialogId(_receiveOutcomes.keys.last);
      }
    }
    notifyListeners();
  }

  @visibleForTesting
  void markCompletionDialogDismissedForTesting(String? transferId) =>
      _markCompletionDialogDismissed(transferId);

  @visibleForTesting
  Set<String> get dismissedCompletionDialogIdsForTesting =>
      Set.unmodifiable(_dismissedCompletionDialogIds);

  void _markIncomingResolved(String? transferId) {
    if (transferId == null || transferId.isEmpty) return;
    _resolvedIncomingIds.remove(transferId);
    _resolvedIncomingIds.add(transferId);
    if (_resolvedIncomingIds.length > 100) {
      _resolvedIncomingIds.removeRange(0, _resolvedIncomingIds.length - 100);
    }
  }

  void _recordReceiveOutcome(String? transferId, ReceiveOutcome outcome) {
    if (transferId == null || transferId.isEmpty) return;
    _receiveOutcomes.remove(transferId);
    _receiveOutcomes[transferId] = outcome;
    while (_receiveOutcomes.length > 50) {
      _receiveOutcomes.remove(_receiveOutcomes.keys.first);
    }
  }

  @visibleForTesting
  void recordReceiveOutcomeForTesting(String transferId, ReceiveOutcome outcome) {
    _recordReceiveOutcome(transferId, outcome);
    notifyListeners();
  }

  @visibleForTesting
  void simulateIncomingTransferCompletedForTesting({
    required String transferId,
    int totalBytes = 1024,
    String message = 'Received successfully',
    Duration autoDismissDelay = const Duration(milliseconds: 2500),
  }) {
    final existing = _activeJobs[transferId] ?? (activeJob?.id == transferId ? activeJob : null);
    if (existing != null && existing.direction == TransferDirection.receiving) {
      existing.status = TransferJobStatus.completed;
      existing.totalBytes = totalBytes;
      existing.bytesTransferred = totalBytes;
      existing.message = message;
    }
    _recordReceiveOutcome(
      transferId,
      ReceiveOutcome(
        status: TransferJobStatus.completed,
        totalBytes: totalBytes,
        message: message,
      ),
    );
    _removePendingIncomingTransfer(transferId);
    _scheduleActiveJobAutoDismiss(autoDismissDelay, transferId);
    notifyListeners();
  }

  // Active transfer job tracking (both send and receive) - single source of truth
  final Map<String, ActiveTransferJob> _activeJobs = {};
  final Map<String, StreamSubscription<dynamic>> _sendSubs = {};
  final Map<String, Timer> _jobAutoDismissTimers = {};

  ActiveTransferJob? get activeJob {
    if (_activeJobs.isEmpty) return null;
    final jobs = _activeJobs.values;
    return jobs.cast<ActiveTransferJob?>().lastWhere(
          (j) => j?.isActive == true,
          orElse: () => jobs.last,
        );
  }

  Map<String, ActiveTransferJob> get activeJobs => Map.unmodifiable(_activeJobs);
  List<ActiveTransferJob> get activeJobsList => List.unmodifiable(_activeJobs.values);
  bool get hasActiveTransfers => _activeJobs.values.any((j) => j.isActive);

  /// Tracks temporary staging directories associated with active multi-peer transfer sessions.
  /// Key: sessionId, Value: absolute directory path.
  final Map<String, String> _sessionStagingDirs = {};
  final Map<String, Timer> _sessionAutoDismissTimers = {};
  final Map<String, List<ActiveTransferJob>> _recentSessionJobs = {};
  List<ActiveTransferJob> _lastCompletedSessionJobs = [];

  List<ActiveTransferJob> get lastCompletedSessionJobs =>
      List.unmodifiable(_lastCompletedSessionJobs);

  List<ActiveTransferJob> getRecentSessionJobs(String sessionId) =>
      List.unmodifiable(_recentSessionJobs[sessionId] ?? const []);

  @visibleForTesting
  Map<String, String> get sessionStagingDirsForTesting =>
      Map.unmodifiable(_sessionStagingDirs);

  ActiveTransferJob? activeJobById(String id) => _activeJobs[id];

  void _setActiveJob(String id, ActiveTransferJob job) {
    _activeJobs[id] = job;
  }

  void _removeActiveJob(String id) {
    final job = _activeJobs[id];
    final sessionId = job?.sessionId;
    _jobAutoDismissTimers[id]?.cancel();
    _jobAutoDismissTimers.remove(id);
    _sendSubs[id]?.cancel();
    _sendSubs.remove(id);
    _activeJobs.remove(id);
    if (sessionId != null) {
      _maybeCleanupSessionStaging(sessionId);
    }
  }

  void _maybeCleanupSessionStaging(String? sessionId) {
    if (sessionId == null) return;
    final stagingDir = _sessionStagingDirs[sessionId];
    if (stagingDir == null) return;

    final hasRemainingJobs = _activeJobs.values.any((j) => j.sessionId == sessionId);
    if (!hasRemainingJobs) {
      PlatformService.cleanupShareStaging(stagingDir: stagingDir);
      _sessionStagingDirs.remove(sessionId);
    }
  }

  void dismissSession(String sessionId) {
    _sessionAutoDismissTimers[sessionId]?.cancel();
    _sessionAutoDismissTimers.remove(sessionId);
    final sessionJobs = _activeJobs.values.where((j) => j.sessionId == sessionId).toList();
    if (sessionJobs.isNotEmpty) {
      _recentSessionJobs[sessionId] = List.of(sessionJobs);
      _lastCompletedSessionJobs = List.of(sessionJobs);
    }
    final jobsToRemove = _activeJobs.values
        .where((j) => j.sessionId == sessionId && !j.isActive)
        .map((j) => j.id)
        .toList();
    for (final id in jobsToRemove) {
      _removeActiveJob(id);
    }
    notifyListeners();
    _maybeTriggerDeferredRebind();
  }

  void _scheduleSessionAutoDismiss(String sessionId, Duration duration) {
    _sessionAutoDismissTimers[sessionId]?.cancel();
    _sessionAutoDismissTimers[sessionId] = Timer(duration, () {
      dismissSession(sessionId);
    });
  }

  void _scheduleActiveJobAutoDismiss([Duration? duration, String? jobId]) {
    final targetId = jobId ?? (activeJob?.id);
    if (targetId == null) return;
    final job = _activeJobs[targetId];
    if (job == null) return;
    // Multi-peer session jobs must NOT be auto-dismissed individually.
    // They are preserved together until the entire session finishes and dismisses.
    if (job.sessionId != null) return;

    _jobAutoDismissTimers[targetId]?.cancel();
    final defaultDuration = (job.isTrustRejection)
        ? const Duration(seconds: 15)
        : const Duration(milliseconds: 2500);
    final effDuration = duration ?? defaultDuration;
    _jobAutoDismissTimers[targetId] = Timer(effDuration, () {
      final current = _activeJobs[targetId];
      if (current != null && !current.isActive) {
        _removeActiveJob(targetId);
        notifyListeners();
        _maybeTriggerDeferredRebind();
      }
    });
  }

  void dismissActiveJob([String? jobId]) {
    final targetId = jobId ?? (activeJob?.id);
    if (targetId != null) {
      final job = _activeJobs[targetId];
      if (job != null && job.sessionId != null) {
        dismissSession(job.sessionId!);
        return;
      }
      _removeActiveJob(targetId);
    } else {
      for (final timer in _jobAutoDismissTimers.values) {
        timer.cancel();
      }
      _jobAutoDismissTimers.clear();
      final sessionsToClean = _sessionStagingDirs.keys.toList();
      _activeJobs.clear();
      for (final sid in sessionsToClean) {
        _maybeCleanupSessionStaging(sid);
      }
    }
    notifyListeners();
    _maybeTriggerDeferredRebind();
  }

  @visibleForTesting
  void setActiveJobForTesting(ActiveTransferJob? job) {
    if (job == null) {
      _activeJobs.clear();
    } else {
      _activeJobs[job.id] = job;
    }
    notifyListeners();
  }

  String _deviceType = 'laptop';
  String? _customDeviceName;
  bool _hasCompletedSetup = false;
  ThemeMode _themeMode = ThemeMode.dark;
  final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

  int _successfulTransfersCount = 0;
  bool _feedbackDismissed = false;
  bool _feedbackSubmitted = false;

  int get successfulTransfersCount => _successfulTransfersCount;
  bool get feedbackDismissed => _feedbackDismissed;
  bool get feedbackSubmitted => _feedbackSubmitted;
  bool get feedbackPromptEligible =>
      !_feedbackDismissed && !_feedbackSubmitted && _successfulTransfersCount >= 5;

  @visibleForTesting
  void setFeedbackStateForTesting({
    int? transfersCount,
    bool? dismissed,
    bool? submitted,
  }) {
    if (transfersCount != null) _successfulTransfersCount = transfersCount;
    if (dismissed != null) _feedbackDismissed = dismissed;
    if (submitted != null) _feedbackSubmitted = submitted;
    notifyListeners();
  }

  Future<void> dismissFeedback() async {
    _feedbackDismissed = true;
    notifyListeners();
    await _saveSettings();
  }

  Future<bool> submitFeedback({
    required int rating,
    String? reviewText,
    String? authorName,
    bool allowWebsiteDisplay = true,
  }) async {
    if (isStoreDistribution) return false;
    try {
      final endpoint = Uri.parse('$_licenseServerUrl/api/v1/feedback');
      final payload = {
        'rating': rating,
        'review_text': reviewText?.trim().isNotEmpty == true ? reviewText!.trim() : null,
        'author_name': authorName?.trim().isNotEmpty == true ? authorName!.trim() : null,
        'platform': 'windows',
        'app_version': BesideVersion.version,
        'allow_website_display': allowWebsiteDisplay,
      };

      final client = http.Client();
      try {
        final response = await client.post(
          endpoint,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        ).timeout(const Duration(seconds: 10));

        if (response.statusCode >= 200 && response.statusCode < 300) {
          _feedbackSubmitted = true;
          await _saveSettings();
          notifyListeners();
          return true;
        }
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('[BesideState] Error submitting feedback: $e');
    }
    return false;
  }

  rust_api.AppLicenseInfo? get licenseInfo => _licenseInfo;
  bool get isPro => _licenseInfo?.isPro ?? false;
  String get licenseTierLabel => isPro ? 'PRO' : 'FREE';
  String? get proLicenseId => _licenseInfo?.licenseId;
  String get licenseServerUrl => _licenseServerUrl;
  bool get proDeactivatedOnPurpose => _proDeactivatedOnPurpose;
  int get lastValidatedAt => _lastValidatedAt;
  StoreEntitlementState get storeEntitlementState => _storeEntitlementState;
  String? get storeLicenseErrorMessage => _storeLicenseErrorMessage;
  bool get storePurchaseInProgress => _storePurchaseInProgress;

  @visibleForTesting
  void setLastValidatedAtForTesting(int timestamp) {
    _lastValidatedAt = timestamp;
  }

  @visibleForTesting
  void setProDeactivatedOnPurposeForTesting(bool value) {
    _proDeactivatedOnPurpose = value;
  }

  @visibleForTesting
  void setLicenseInfoForTesting(rust_api.AppLicenseInfo info) {
    _licenseInfo = info;
    notifyListeners();
  }

  @visibleForTesting
  void setDeviceInfoForTesting(rust_api.AppDeviceInfo info) {
    _deviceInfo = info;
    notifyListeners();
  }

  @visibleForTesting
  void setTrustedPeersForTesting(List<rust_api.TrustedPeer> peers) {
    _trustedPeers = List.from(peers);
    unawaited(_probeCachedTrustedPeers());
    notifyListeners();
  }

  @visibleForTesting
  void setPathsForTesting({String? configDir, String? saveDirectory}) {
    if (configDir != null) _configDir = configDir;
    if (saveDirectory != null) _saveDirectory = saveDirectory;
  }

  /// Evaluates whether an incoming transfer event is eligible for automatic
  /// acceptance without an interactive prompt.
  ///
  /// Security invariants:
  /// - Auto-accept is off by default (`_autoAcceptTrusted == false`).
  /// - Requires Beside Pro (`isPro == true`).
  /// - Applies strictly to verified paired devices (`event.isTrusted == true`
  ///   and non-empty `peerFingerprint` matching the trusted device list).
  bool shouldAutoAcceptIncomingEvent(rust_api.ListenerEvent event) {
    if (isPeerBlocked(event.peerFingerprint) ||
        isPeerInCooldown(event.peerFingerprint)) {
      return false;
    }
    final fp = event.peerFingerprint?.trim() ?? '';
    if (fp.isEmpty) {
      return false;
    }
    if (_trustedPeers.isNotEmpty &&
        !_trustedPeers.any((p) => p.fingerprint == fp)) {
      return false;
    }
    // Direct chat/text messages from trusted/paired peers are always auto-accepted
    final isText = (event.fileName == 'Direct Message') ||
        (event.fileName?.contains('beside_text_') ?? false) ||
        (event.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);
    if (isText && event.isTrusted == true) {
      return true;
    }
    if (!_autoAcceptTrusted || !isPro) {
      return false;
    }
    if (event.autoAccepted != true || event.isTrusted != true) {
      return false;
    }
    return true;
  }

  Future<void> setLicenseServerUrl(String url) async {
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    _licenseServerUrl = trimmed.isEmpty ? defaultLicenseServerUrl : trimmed;
    await _saveSettings();
    notifyListeners();
  }

  ThemeMode get themeMode => _themeMode;
  bool get isDarkMode =>
      _themeMode == ThemeMode.dark ||
      (_themeMode == ThemeMode.system &&
          PlatformDispatcher.instance.platformBrightness == Brightness.dark);

  Future<void> setThemeMode(ThemeMode mode) async {
    if (!isPro && mode != ThemeMode.dark) {
      return;
    }
    _themeMode = mode;
    themeModeNotifier.value = mode;
    BesideColors.isDark = isDarkMode;
    await PlatformService.setWindowTheme(BesideColors.isDark);
    await _saveSettings();
    notifyListeners();
  }

  rust_api.AppDeviceInfo? get deviceInfo => _deviceInfo;
  String? get configDir => _configDir;
  String? get saveDirectory => _saveDirectory;
  bool get autoAcceptTrusted => _autoAcceptTrusted;
  String get deviceType => _deviceType;
  String? get customDeviceName => _customDeviceName;
  bool get hasCompletedSetup => _hasCompletedSetup;

  @visibleForTesting
  void setHasCompletedSetupForTesting(bool value) {
    _hasCompletedSetup = value;
    notifyListeners();
  }

  Future<void> completeSetup({
    required String deviceName,
    required String deviceType,
  }) async {
    _hasCompletedSetup = true;
    await updateDeviceProfile(name: deviceName, type: deviceType);
    await _saveSettings();
    notifyListeners();
  }
  bool get isDiscovering => _isDiscovering;
  bool get isListening => _isListening;
  bool get isReceivingPaused => _isReceivingPaused;
  bool get backgroundVisibility => _backgroundVisibility;
  bool get startWithWindows => _startWithWindows;
  bool get startupConsentAsked => _startupConsentAsked;
  bool get trayHintShown => _trayHintShown;
  bool get explorerContextMenu => _explorerContextMenu;
  bool get autoCopyReceivedText => _autoCopyReceivedText;
  bool get hideMessagePreviews => _hideMessagePreviews;
  bool get isInitialized => _initialized;
  bool get shouldPromptStartupConsent =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.windows &&
      _initialized &&
      !_startupConsentAsked &&
      !_startWithWindows;
  String? get boundAddress => _boundAddress;
  int? get listenerPort => _listenerPort;
  /// Devices that are available right now: discovered on the network, plus devices the user
  /// connected to by IP. Paired devices that are offline are NOT in this list (they stay in
  /// [trustedPeers] / the Trusted Devices screen); one logical device appears exactly once.
  List<rust_api.DiscoveredPeerCard> get discoveredPeers => _availablePeers();
  List<rust_api.DiscoveredPeerCard> get onlinePairedPeers =>
      _availablePeers().where((p) => p.isTrusted).toList();

  // Multi-peer selection state
  final Set<String> _selectedPeerFingerprints = {};
  Set<String> get selectedPeerFingerprints => Set.unmodifiable(_selectedPeerFingerprints);
  bool isPeerSelected(String fingerprint) => _selectedPeerFingerprints.contains(_normalizeFp(fingerprint));
  int get selectedPeerCount => _selectedPeerFingerprints.length;

  List<rust_api.DiscoveredPeerCard> get selectedPeers {
    final all = discoveredPeers;
    return all.where((p) => _selectedPeerFingerprints.contains(_normalizeFp(p.fingerprint))).toList();
  }

  /// Toggles selection of a discovered peer.
  /// Enforces pairing requirement and Free-tier single recipient gate.
  /// Returns a String error code if selection cannot proceed (e.g. 'BESIDE_PRO_REQUIRED', 'DEVICE_NOT_PAIRED'), or null on success.
  String? togglePeerSelection(rust_api.DiscoveredPeerCard peer) {
    final fp = _normalizeFp(peer.fingerprint);
    if (_selectedPeerFingerprints.contains(fp)) {
      _selectedPeerFingerprints.remove(fp);
      notifyListeners();
      return null;
    }
    if (!peer.isTrusted) {
      return 'DEVICE_NOT_PAIRED';
    }
    if (!isPro && _selectedPeerFingerprints.isNotEmpty) {
      return 'BESIDE_PRO_REQUIRED';
    }
    _selectedPeerFingerprints.add(fp);
    notifyListeners();
    return null;
  }

  /// Selects all currently online paired peers, subject to license policy.
  String? selectAllPairedPeers() {
    final paired = onlinePairedPeers;
    if (paired.isEmpty) return null;
    if (!isPro) {
      _selectedPeerFingerprints.clear();
      _selectedPeerFingerprints.add(_normalizeFp(paired.first.fingerprint));
      notifyListeners();
      if (paired.length > 1) {
        return 'BESIDE_PRO_REQUIRED';
      }
      return null;
    }
    _selectedPeerFingerprints.clear();
    for (final p in paired) {
      _selectedPeerFingerprints.add(_normalizeFp(p.fingerprint));
    }
    notifyListeners();
    return null;
  }

  void clearPeerSelection() {
    if (_selectedPeerFingerprints.isNotEmpty) {
      _selectedPeerFingerprints.clear();
      notifyListeners();
    }
  }

  @visibleForTesting
  void setPeerSelectionForTesting(Iterable<String> fps) {
    _selectedPeerFingerprints.clear();
    _selectedPeerFingerprints.addAll(fps.map(_normalizeFp));
    notifyListeners();
  }

  // Device Groups state and persistence
  File get _deviceGroupsFile => File('$_configDir/device_groups.json');
  List<DeviceGroup> _deviceGroups = [];
  List<DeviceGroup> get deviceGroups => List.unmodifiable(_deviceGroups);

  Future<void> loadDeviceGroups() async {
    if (_configDir == null) return;
    if (!_deviceGroupsFile.existsSync()) {
      _deviceGroups = [];
      notifyListeners();
      return;
    }
    try {
      final jsonStr = await _deviceGroupsFile.readAsString();
      final decoded = jsonDecode(jsonStr);
      if (decoded is List) {
        _deviceGroups = decoded
            .map((e) => DeviceGroup.fromJson(e as Map<String, dynamic>))
            .toList();
      } else {
        throw FormatException('Device groups JSON root is not a list');
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[BesideState] Corrupted device_groups.json detected: $e');
      await _backupAndResetCorruptFile(_deviceGroupsFile, '[]');
      _deviceGroups = [];
      notifyListeners();
    }
  }

  Future<void> _removeFingerprintFromGroups(String fingerprint) async {
    final norm = _normalizeFp(fingerprint);
    bool changed = false;
    for (int i = 0; i < _deviceGroups.length; i++) {
      final g = _deviceGroups[i];
      if (g.peerFingerprints.any((fp) => _normalizeFp(fp) == norm)) {
        final updatedFps = g.peerFingerprints.where((fp) => _normalizeFp(fp) != norm).toList();
        _deviceGroups[i] = g.copyWith(peerFingerprints: updatedFps);
        changed = true;
      }
    }
    if (changed) {
      await _saveDeviceGroups();
      notifyListeners();
    }
  }

  Future<void> _removeAllFingerprintsFromGroups() async {
    bool changed = false;
    for (int i = 0; i < _deviceGroups.length; i++) {
      final g = _deviceGroups[i];
      if (g.peerFingerprints.isNotEmpty) {
        _deviceGroups[i] = g.copyWith(peerFingerprints: const []);
        changed = true;
      }
    }
    if (changed) {
      await _saveDeviceGroups();
      notifyListeners();
    }
  }

  Future<void> _saveDeviceGroups() async {
    if (_configDir == null) return;
    try {
      final jsonStr = jsonEncode(_deviceGroups.map((g) => g.toJson()).toList());
      await _safeAtomicWriteString(_deviceGroupsFile, jsonStr);
    } catch (e) {
      debugPrint('[BesideState] Failed to save device_groups.json: $e');
    }
  }

  static const String _groupControlPrefix = '__beside_group_ctrl__:';
  static const String _groupMessagePrefix = '__beside_group_msg__:';

  late final CallController callController = CallController(
    sendSignal: sendCallSignal,
  );

  /// Sends an encrypted WebRTC call signaling packet over Closr's mTLS peer channel.
  Future<void> sendCallSignal(
    rust_api.DiscoveredPeerCard peer,
    String payload,
  ) async {
    if (_configDir == null || _configDir!.isEmpty) return;
    final addr = resolveBestPeerEndpoint(peer) ?? '';
    if (addr.isEmpty) return;
    final item = rust_api.AppBatchSendItem(
      localPath: payload,
      relpath: '__beside_native_text__',
    );
    final target = rust_api.AppMultiPeerTarget(
      transferId: BesideId.generate('callsig'),
      peerAddr: addr,
      peerFingerprint: peer.fingerprint,
      peerName: peer.deviceName,
    );
    try {
      final stream = rust_api.sendBatchToMultiplePeers(
        configDir: _configDir!,
        targets: [target],
        items: [item],
        maxConcurrent: 1,
      );
      stream.listen((_) {}, onError: (_) {});
    } catch (e) {
      debugPrint('[BesideState] Call signal send failed: $e');
    }
  }

  final Set<String> _groupSyncedPeerFingerprints = {};
  final Map<String, ({String groupId, DateTime expiresAt})> _pendingIncomingGroupFileRoutes = {};

  /// Optional test hook invoked whenever a group control packet is broadcast.
  @visibleForTesting
  void Function(Map<String, dynamic> payload, List<String> recipientFingerprints)?
      onGroupControlSentForTesting;

  /// Builds a wire-serializable map for [group] that includes the local device's
  /// fingerprint in `allMembers` so every receiving member device can compute its
  /// own `peerFingerprints` (all members minus self).
  Map<String, dynamic> _buildGroupSyncMap(DeviceGroup group) {
    final localFp = _normalizeFp(_deviceInfo?.fingerprint ?? '');
    final allMembers = <String>{
      if (localFp.isNotEmpty) localFp,
      ...group.peerFingerprints.map(_normalizeFp).where((fp) => fp.isNotEmpty),
    }.toList();
    return {
      'id': group.id,
      'name': group.name,
      'iconName': group.iconName,
      'allMembers': allMembers,
      'createdAt': group.createdAt.toIso8601String(),
      'updatedAt': group.updatedAt.toIso8601String(),
    };
  }

  /// Applies an incoming group sync payload (`upsert`, `delete`, or `group_file_intent`)
  /// received from [senderFingerprint].
  @visibleForTesting
  Future<void> applyIncomingGroupSyncMap(
    Map<String, dynamic> data, {
    required String senderFingerprint,
  }) async {
    final action = data['action'] as String? ?? 'upsert';
    final senderNorm = _normalizeFp(senderFingerprint);
    final localNorm = _normalizeFp(_deviceInfo?.fingerprint ?? '');

    if (action == 'delete') {
      final groupId = data['groupId'] as String?;
      if (groupId != null && groupId.isNotEmpty) {
        final before = _deviceGroups.length;
        _deviceGroups.removeWhere((g) => g.id == groupId);
        if (_deviceGroups.length != before) {
          await _saveDeviceGroups();
          notifyListeners();
        }
      }
      return;
    }

    final groupMap = (data['group'] as Map?)?.cast<String, dynamic>() ?? data;
    final groupId = groupMap['id'] as String? ?? '';
    if (groupId.isEmpty) return;

    final rawMembers = <String>{
      if (senderNorm.isNotEmpty) senderNorm,
      ...(groupMap['allMembers'] as List<dynamic>? ??
              groupMap['peerFingerprints'] as List<dynamic>? ??
              const [])
          .map((e) => _normalizeFp(e.toString()))
          .where((fp) => fp.isNotEmpty),
    };

    // If our local fingerprint is known and an explicit `allMembers` list was sent
    // that no longer includes us, remove the group locally (we were removed from the group).
    if (localNorm.isNotEmpty &&
        groupMap.containsKey('allMembers') &&
        !rawMembers.contains(localNorm)) {
      final before = _deviceGroups.length;
      _deviceGroups.removeWhere((g) => g.id == groupId);
      if (_deviceGroups.length != before) {
        await _saveDeviceGroups();
        notifyListeners();
      }
      return;
    }

    final peerFps = rawMembers
        .where((fp) => fp.isNotEmpty && fp != localNorm)
        .toList();
    if (peerFps.isEmpty) return;

    final createdAt = DateTime.tryParse(groupMap['createdAt'] as String? ?? '') ??
        DateTime.now();
    final updatedAt = DateTime.tryParse(groupMap['updatedAt'] as String? ?? '') ??
        DateTime.now();
    final incomingGroup = DeviceGroup(
      id: groupId,
      name: (groupMap['name'] as String?)?.trim().isNotEmpty == true
          ? (groupMap['name'] as String).trim()
          : 'Device Group',
      iconName: groupMap['iconName'] as String? ?? 'group',
      peerFingerprints: peerFps,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );

    final existingIdx = _deviceGroups.indexWhere((g) => g.id == groupId);
    if (existingIdx != -1) {
      _deviceGroups[existingIdx] = incomingGroup;
    } else {
      _deviceGroups.add(incomingGroup);
    }
    await _saveDeviceGroups();

    if (action == 'group_file_intent' && senderNorm.isNotEmpty) {
      _pendingIncomingGroupFileRoutes[senderNorm] = (
        groupId: groupId,
        expiresAt: DateTime.now().add(const Duration(minutes: 2)),
      );
    }

    notifyListeners();
  }

  /// Sends a silent background group sync control packet to online group members.
  Future<void> _broadcastGroupSync({
    required String action,
    DeviceGroup? group,
    String? groupId,
    List<String>? targetFingerprints,
  }) async {
    final fps = (targetFingerprints ?? group?.peerFingerprints ?? const <String>[])
        .map(_normalizeFp)
        .where((fp) => fp.isNotEmpty)
        .toSet();
    final payload = <String, dynamic>{
      'action': action,
      'groupId': group?.id ?? groupId,
      if (group != null) 'group': _buildGroupSyncMap(group),
    };
    onGroupControlSentForTesting?.call(payload, fps.toList());
    if (fps.isEmpty || _configDir == null) return;

    final onlineTargets = discoveredPeers
        .where((p) => p.isTrusted && fps.contains(_normalizeFp(p.fingerprint)))
        .toList();
    if (onlineTargets.isEmpty) return;

    final wireText = '$_groupControlPrefix${jsonEncode(payload)}';
    final item = rust_api.AppBatchSendItem(
      localPath: wireText,
      relpath: '__beside_native_text__',
    );
    final targets = <rust_api.AppMultiPeerTarget>[];
    for (final peer in onlineTargets) {
      final addr = resolveBestPeerEndpoint(peer) ?? '';
      if (addr.isEmpty) continue;
      targets.add(rust_api.AppMultiPeerTarget(
        transferId: BesideId.generate('gctrl'),
        peerAddr: addr,
        peerFingerprint: peer.fingerprint,
        peerName: peer.deviceName,
      ));
    }
    if (targets.isEmpty) return;

    try {
      final stream = rust_api.sendBatchToMultiplePeers(
        configDir: _configDir!,
        targets: targets,
        items: [item],
        maxConcurrent: 4,
      );
      stream.listen((_) {}, onError: (_) {});
    } catch (e) {
      debugPrint('[BesideState] Group sync broadcast skipped/failed: $e');
    }
  }

  void _syncGroupsWithDiscoveredPeer(rust_api.DiscoveredPeerCard peer) {
    if (!peer.isTrusted) return;
    final norm = _normalizeFp(peer.fingerprint);
    if (norm.isEmpty || _groupSyncedPeerFingerprints.contains(norm)) return;
    final matchingGroups = _deviceGroups
        .where((g) => g.peerFingerprints.any((fp) => _normalizeFp(fp) == norm))
        .toList();
    if (matchingGroups.isEmpty) return;
    _groupSyncedPeerFingerprints.add(norm);
    for (final g in matchingGroups) {
      unawaited(_broadcastGroupSync(
        action: 'upsert',
        group: g,
        targetFingerprints: [norm],
      ));
    }
  }

  Future<void> createDeviceGroup({
    required String name,
    required List<String> peerFingerprints,
    String iconName = 'group',
  }) async {
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final now = DateTime.now();
    final group = DeviceGroup(
      id: BesideId.generate('grp'),
      name: name.trim().isEmpty ? 'Unnamed Group' : name.trim(),
      iconName: iconName,
      peerFingerprints: List.from(peerFingerprints.map(_normalizeFp)),
      createdAt: now,
      updatedAt: now,
    );
    _deviceGroups.add(group);
    await _saveDeviceGroups();
    notifyListeners();
    unawaited(_broadcastGroupSync(action: 'upsert', group: group));
  }

  Future<void> updateDeviceGroup(DeviceGroup updatedGroup) async {
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final idx = _deviceGroups.indexWhere((g) => g.id == updatedGroup.id);
    if (idx != -1) {
      final oldFps = _deviceGroups[idx].peerFingerprints.map(_normalizeFp).toSet();
      final stamped = updatedGroup.copyWith(updatedAt: DateTime.now());
      _deviceGroups[idx] = stamped;
      await _saveDeviceGroups();
      notifyListeners();
      final allAffectedFps = <String>{
        ...oldFps,
        ...stamped.peerFingerprints.map(_normalizeFp),
      }.toList();
      unawaited(_broadcastGroupSync(
        action: 'upsert',
        group: stamped,
        targetFingerprints: allAffectedFps,
      ));
    }
  }

  Future<void> deleteDeviceGroup(String groupId) async {
    final idx = _deviceGroups.indexWhere((g) => g.id == groupId);
    final removedGroup = idx != -1 ? _deviceGroups[idx] : null;
    _deviceGroups.removeWhere((g) => g.id == groupId);
    await _saveDeviceGroups();
    notifyListeners();
    if (removedGroup != null) {
      unawaited(_broadcastGroupSync(
        action: 'delete',
        groupId: groupId,
        targetFingerprints: removedGroup.peerFingerprints,
      ));
    }
  }

  /// Selects all online paired members of the given device group.
  /// Returns a map with {'online': int, 'offline': int, 'error': String?}
  Map<String, dynamic> selectDeviceGroup(DeviceGroup group) {
    if (!isPro) {
      return {'online': 0, 'offline': group.peerFingerprints.length, 'error': 'BESIDE_PRO_REQUIRED'};
    }
    final allOnline = onlinePairedPeers;
    final groupFps = group.peerFingerprints.map(_normalizeFp).toSet();
    final matchingOnline = allOnline.where((p) => groupFps.contains(_normalizeFp(p.fingerprint))).toList();
    final offlineCount = groupFps.length - matchingOnline.length;

    _selectedPeerFingerprints.clear();
    for (final p in matchingOnline) {
      _selectedPeerFingerprints.add(_normalizeFp(p.fingerprint));
    }
    notifyListeners();

    return {
      'online': matchingOnline.length,
      'offline': offlineCount > 0 ? offlineCount : 0,
      'error': null,
    };
  }

  int getGroupOnlineCount(DeviceGroup group) {
    final groupFps = group.peerFingerprints.map(_normalizeFp).toSet();
    return discoveredPeers.where((p) => groupFps.contains(_normalizeFp(p.fingerprint))).length;
  }

  List<rust_api.DiscoveredPeerCard> getGroupOnlinePeers(DeviceGroup group) {
    final groupFps = group.peerFingerprints.map(_normalizeFp).toSet();
    return discoveredPeers.where((p) => groupFps.contains(_normalizeFp(p.fingerprint))).toList();
  }

  rust_api.DiscoveredPeerCard resolvePeerCard(String fingerprint) {
    final norm = _normalizeFp(fingerprint);
    return discoveredPeers.firstWhere(
      (p) => _normalizeFp(p.fingerprint) == norm,
      orElse: () {
        final cached = peerEndpointCacheEntry(norm);
        final trusted = _trustedPeers.cast<rust_api.TrustedPeer?>().firstWhere(
          (t) => _normalizeFp(t?.fingerprint ?? '') == norm,
          orElse: () => null,
        );
        final lastMsg = getLastMessageForPeer(norm);
        final name = cached?.deviceName ??
            trusted?.deviceName ??
            (lastMsg != null && lastMsg.senderName.isNotEmpty ? lastMsg.senderName : 'Closr Device');
        return rust_api.DiscoveredPeerCard(
          instanceName: name,
          deviceName: name,
          fingerprint: norm,
          addresses: cached?.addresses ?? const [],
          port: cached?.port ?? 61734,
          pairingOpen: false,
          isTrusted: trusted != null,
          deviceType: cached?.deviceType ?? 'unknown',
          endpoints: cached?.endpoints ?? const [],
        );
      },
    );
  }

  Future<void> addDeviceToGroup(String groupId, String peerFingerprint) async {
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final norm = _normalizeFp(peerFingerprint);
    final idx = _deviceGroups.indexWhere((g) => g.id == groupId);
    if (idx != -1) {
      final g = _deviceGroups[idx];
      if (!g.peerFingerprints.any((fp) => _normalizeFp(fp) == norm)) {
        final updatedFps = [...g.peerFingerprints, norm];
        final updatedGroup = g.copyWith(
          peerFingerprints: updatedFps,
          updatedAt: DateTime.now(),
        );
        _deviceGroups[idx] = updatedGroup;
        await _saveDeviceGroups();
        notifyListeners();
        unawaited(_broadcastGroupSync(action: 'upsert', group: updatedGroup));
      }
    }
  }

  Future<void> removeDeviceFromGroup(String groupId, String peerFingerprint) async {
    final norm = _normalizeFp(peerFingerprint);
    final idx = _deviceGroups.indexWhere((g) => g.id == groupId);
    if (idx != -1) {
      final g = _deviceGroups[idx];
      final oldFps = List<String>.from(g.peerFingerprints);
      final updatedFps = g.peerFingerprints.where((fp) => _normalizeFp(fp) != norm).toList();
      final updatedGroup = g.copyWith(
        peerFingerprints: updatedFps,
        updatedAt: DateTime.now(),
      );
      _deviceGroups[idx] = updatedGroup;
      await _saveDeviceGroups();
      notifyListeners();
      unawaited(_broadcastGroupSync(
        action: 'upsert',
        group: updatedGroup,
        targetFingerprints: oldFps,
      ));
    }
  }

  Future<void> renameDeviceGroup(String groupId, String newName) async {
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final idx = _deviceGroups.indexWhere((g) => g.id == groupId);
    if (idx != -1) {
      final updatedGroup = _deviceGroups[idx].copyWith(
        name: trimmed,
        updatedAt: DateTime.now(),
      );
      _deviceGroups[idx] = updatedGroup;
      await _saveDeviceGroups();
      notifyListeners();
      unawaited(_broadcastGroupSync(action: 'upsert', group: updatedGroup));
    }
  }

  static bool _isImageFilePath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.heic');
  }

  Future<String?> sendGroupTextMessage({
    required DeviceGroup group,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final onlinePeers = getGroupOnlinePeers(group);
    if (onlinePeers.isEmpty) {
      throw Exception('NO_ONLINE_PEERS');
    }

    final msgId = BesideId.generate('msg');
    final outgoingMsg = ChatMessage(
      id: msgId,
      conversationFingerprint: group.id,
      senderFingerprint: deviceInfo?.fingerprint ?? 'local',
      senderName: 'You',
      isOutgoing: true,
      timestamp: DateTime.now(),
      type: ChatMessageType.text,
      text: trimmed,
      status: ChatMessageStatus.sending,
    );
    addChatMessage(outgoingMsg);

    final envelope = jsonEncode({
      'groupId': group.id,
      'group': _buildGroupSyncMap(group),
      'text': trimmed,
    });
    final wireText = '$_groupMessagePrefix$envelope';
    final item = rust_api.AppBatchSendItem(
      localPath: wireText,
      relpath: '__beside_native_text__',
    );
    final totalBytes = utf8.encode(trimmed).length;

    try {
      final sessionId = await startMultiPeerSendJob(
        peers: onlinePeers,
        items: [item],
        totalBytes: totalBytes,
        isTextMessage: true,
        textMessageContent: trimmed,
        suppressIndividualChatLog: true,
      );
      updateChatMessage(group.id, msgId, (m) {
        m.status = ChatMessageStatus.delivered;
      });
      return sessionId;
    } catch (e) {
      updateChatMessage(group.id, msgId, (m) {
        m.status = ChatMessageStatus.failed;
        m.errorMessage = e.toString();
      });
      rethrow;
    }
  }

  Future<String?> sendGroupFiles({
    required DeviceGroup group,
    required List<rust_api.AppBatchSendItem> items,
    required int totalBytes,
    bool isFolder = false,
  }) async {
    if (items.isEmpty) return null;
    if (!isPro) {
      throw Exception('BESIDE_PRO_REQUIRED');
    }
    final onlinePeers = getGroupOnlinePeers(group);
    if (onlinePeers.isEmpty) {
      throw Exception('NO_ONLINE_PEERS');
    }

    final msgId = BesideId.generate('msg');
    final firstItem = items.first;
    final outgoingMsg = ChatMessage(
      id: msgId,
      conversationFingerprint: group.id,
      senderFingerprint: deviceInfo?.fingerprint ?? 'local',
      senderName: 'You',
      isOutgoing: true,
      timestamp: DateTime.now(),
      type: isFolder
          ? ChatMessageType.folder
          : (items.length == 1 && _isImageFilePath(firstItem.localPath)
              ? ChatMessageType.photo
              : ChatMessageType.file),
      fileName: items.length == 1 ? firstItem.relpath : 'Batch (${items.length} files)',
      filePath: items.length == 1 ? firstItem.localPath : null,
      fileSize: totalBytes,
      fileCount: items.length,
      isFolder: isFolder,
      status: ChatMessageStatus.transferring,
      progress: 0.0,
    );
    addChatMessage(outgoingMsg);

    unawaited(_broadcastGroupSync(
      action: 'group_file_intent',
      group: group,
      targetFingerprints: onlinePeers.map((p) => p.fingerprint).toList(),
    ));

    try {
      final sessionId = await startMultiPeerSendJob(
        peers: onlinePeers,
        items: items,
        totalBytes: totalBytes,
        isTextMessage: false,
        suppressIndividualChatLog: true,
      );
      updateChatMessage(group.id, msgId, (m) {
        m.status = ChatMessageStatus.delivered;
        m.progress = 1.0;
      });
      return sessionId;
    } catch (e) {
      updateChatMessage(group.id, msgId, (m) {
        m.status = ChatMessageStatus.failed;
        m.errorMessage = e.toString();
      });
      rethrow;
    }
  }

  ChatMessage? getLastMessageForGroup(String groupId) => getLastMessageForPeer(groupId);

  @visibleForTesting
  void setDeviceGroupsForTesting(List<DeviceGroup> groups) {
    _deviceGroups = List.from(groups);
    notifyListeners();
  }

  /// True while a user-triggered refresh/reconciliation is running.
  bool get isRefreshing => _isRefreshing;

  @visibleForTesting
  void setIsDiscoveringForTesting(bool value) {
    _isDiscovering = value;
    notifyListeners();
  }

  @visibleForTesting
  void setRefreshingForTesting(bool value) {
    _isRefreshing = value;
    notifyListeners();
  }

  /// Whether [peer] is a device connected by IP rather than found by mDNS.
  bool isManualPeer(rust_api.DiscoveredPeerCard peer) =>
      _manualPeers.containsKey(_peerKey(peer)) &&
      !_peers.containsKey(_normalizeFp(peer.fingerprint));

  static bool _isPlaceholderFingerprint(String fp) =>
      fp.isEmpty || RegExp(r'^0+$').hasMatch(fp);

  static String _normalizeFp(String fp) => fp.trim().toLowerCase();

  static String _peerKey(rust_api.DiscoveredPeerCard p) {
    if (_isPlaceholderFingerprint(p.fingerprint)) return p.instanceName;
    return _normalizeFp(p.fingerprint);
  }

  /// Merges discovered and manual devices into one list with one entry per identity.
  /// A manual entry is dropped as soon as mDNS finds the same device (same fingerprint, or
  /// one of its endpoints matches the manual address), so it can never show up twice.
  List<rust_api.DiscoveredPeerCard> _availablePeers() {
    final result = <rust_api.DiscoveredPeerCard>[
      for (final p in _peers.values)
        if (!isPeerBlocked(p.fingerprint)) p,
    ];
    final discoveredEndpoints = <String>{
      for (final p in _peers.values) ...p.endpoints,
    };
    final discoveredHosts = <String>{
      for (final p in _peers.values) ...p.addresses,
    };
    for (final m in _manualPeers.values) {
      final fp = _normalizeFp(m.fingerprint);
      if (isPeerBlocked(fp)) continue;
      if (!_isPlaceholderFingerprint(fp) && _peers.containsKey(fp)) continue;
      final dup = m.endpoints.any(discoveredEndpoints.contains) ||
          (m.addresses.isNotEmpty && m.addresses.every(discoveredHosts.contains));
      if (dup && _isPlaceholderFingerprint(fp)) continue;
      result.add(m);
    }
    return result;
  }

  /// Returns all active devices visible under [status].
  /// Only online/reachable devices are returned; offline paired devices stay in
  /// [trustedPeers] (accessible in Settings -> Paired Devices) and are never
  /// displayed in the active discovery screen or sending menus.
  List<rust_api.DiscoveredPeerCard> visiblePeers({
    DeviceStatusFilter status = DeviceStatusFilter.nearby,
  }) {
    return _availablePeers();
  }

  // ==========================================
  // PEER BLOCK / MUTE & INCOMING COOLDOWN
  // ==========================================
  final Map<String, BlockedPeerEntry> _blockedPeers = {};
  final Map<String, int> _peerDeclineCounts = {};
  final Map<String, DateTime> _peerCooldownUntil = {};

  List<BlockedPeerEntry> get blockedPeers {
    final list = _blockedPeers.values.toList();
    list.sort((a, b) => b.blockedAt.compareTo(a.blockedAt));
    return List.unmodifiable(list);
  }

  bool isPeerBlocked(String? fingerprint) {
    if (fingerprint == null || fingerprint.trim().isEmpty) return false;
    final norm = _normalizeFp(fingerprint);
    if (_isPlaceholderFingerprint(norm)) return false;
    return _blockedPeers.containsKey(norm);
  }

  bool isPeerInCooldown(String? fingerprint, {DateTime? now}) {
    if (fingerprint == null || fingerprint.trim().isEmpty) return false;
    final norm = _normalizeFp(fingerprint);
    if (_isPlaceholderFingerprint(norm)) return false;
    final until = _peerCooldownUntil[norm];
    if (until == null) return false;
    final current = now ?? DateTime.now();
    if (current.isBefore(until)) {
      return true;
    }
    _peerCooldownUntil.remove(norm);
    _peerDeclineCounts.remove(norm);
    return false;
  }

  Duration? remainingCooldownForPeer(String? fingerprint, {DateTime? now}) {
    if (!isPeerInCooldown(fingerprint, now: now)) return null;
    final norm = _normalizeFp(fingerprint!);
    final until = _peerCooldownUntil[norm];
    if (until == null) return null;
    final current = now ?? DateTime.now();
    final diff = until.difference(current);
    return diff.isNegative ? null : diff;
  }

  void recordPeerDeclined(String? fingerprint, {DateTime? now}) {
    if (fingerprint == null || fingerprint.trim().isEmpty) return;
    final norm = _normalizeFp(fingerprint);
    if (_isPlaceholderFingerprint(norm)) return;
    final current = now ?? DateTime.now();
    final count = (_peerDeclineCounts[norm] ?? 0) + 1;
    _peerDeclineCounts[norm] = count;
    if (count >= BesideConstants.maxDeclinesBeforeCooldown) {
      _peerCooldownUntil[norm] = current.add(BesideConstants.incomingDeclineCooldown);
    }
    notifyListeners();
  }

  void clearPeerCooldown(String? fingerprint) {
    if (fingerprint == null || fingerprint.trim().isEmpty) return;
    final norm = _normalizeFp(fingerprint);
    final removedCount = _peerDeclineCounts.remove(norm) != null;
    final removedUntil = _peerCooldownUntil.remove(norm) != null;
    if (removedCount || removedUntil) {
      notifyListeners();
    }
  }

  Future<void> blockPeer(String fingerprint, {String? deviceName}) async {
    final norm = _normalizeFp(fingerprint);
    if (_isPlaceholderFingerprint(norm)) return;
    if (norm == _normalizeFp(_deviceInfo?.fingerprint ?? '')) return;

    final resolvedName = (deviceName != null && deviceName.trim().isNotEmpty)
        ? deviceName.trim()
        : (_peers[norm]?.deviceName ??
            _manualPeers[norm]?.deviceName ??
            _peerEndpointCache[norm]?.deviceName ??
            _trustedPeers
                .where((p) => _normalizeFp(p.fingerprint) == norm)
                .map((p) => p.deviceName)
                .firstOrNull ??
            'Blocked Device');

    _blockedPeers[norm] = BlockedPeerEntry(
      fingerprint: norm,
      deviceName: resolvedName,
      blockedAt: DateTime.now(),
    );

    if (_trustedPeers.any((p) => _normalizeFp(p.fingerprint) == norm)) {
      await revokeDevice(norm);
    }

    final pendingFromPeer = _pendingIncomingTransfers
        .where((e) => _normalizeFp(e.peerFingerprint ?? '') == norm)
        .toList();
    for (final req in pendingFromPeer) {
      final tid = req.transferId;
      if (tid != null && tid.isNotEmpty) {
        await confirmIncomingTransfer(tid, false);
      } else {
        _removePendingIncomingTransfer(null);
      }
    }

    if (_activeIncomingPairing != null &&
        _normalizeFp(_activeIncomingPairing!.peerFingerprint ?? '') == norm) {
      final sid = _activeIncomingPairing!.sessionId ?? '';
      await confirmIncomingPairing(sid, false);
    }

    await _removeFingerprintFromGroups(norm);
    notifyListeners();
    await _saveSettings();
  }

  Future<void> unblockPeer(String fingerprint) async {
    final norm = _normalizeFp(fingerprint);
    _blockedPeers.remove(norm);
    _peerDeclineCounts.remove(norm);
    _peerCooldownUntil.remove(norm);
    notifyListeners();
    await _saveSettings();
  }

  Future<void> clearAllBlockedPeers() async {
    _blockedPeers.clear();
    _peerDeclineCounts.clear();
    _peerCooldownUntil.clear();
    notifyListeners();
    await _saveSettings();
  }

  List<rust_api.TrustedPeer> get trustedPeers => _trustedPeers;
  rust_api.ListenerEvent? get activeIncomingPairing => _activeIncomingPairing;
  rust_api.ListenerEvent? get activeIncomingTransfer =>
      _pendingIncomingTransfers.isNotEmpty ? _pendingIncomingTransfers.first : null;
  List<rust_api.ListenerEvent> get pendingIncomingTransfers =>
      List.unmodifiable(_pendingIncomingTransfers);
  List<rust_api.ListenerEvent> get expiredIncomingTransfers =>
      List.unmodifiable(_expiredIncomingTransfers);

  // Update checker getters & testing hooks
  bool get checkUpdatesAutomatically => _checkUpdatesAutomatically;
  bool get includePreReleases => _includePreReleases;
  DateTime? get lastUpdateCheckAt => _lastUpdateCheckAt;
  DateTime? get updateRateLimitResetAt => _updateRateLimitResetAt;
  String? get updateEtag => _updateEtag;
  String? get skippedUpdateVersion => _skippedUpdateVersion;
  ReleaseInfo? get latestReleaseInfo => _latestReleaseInfo;
  UpdateCheckStatus get updateCheckStatus => _updateCheckStatus;
  bool get isCheckingForUpdates =>
      _updateCheckStatus == UpdateCheckStatus.checking;
  String get updateStatusMessage => _updateStatusMessage;
  String get currentAppVersion => _updateService.currentVersion;

  String get formattedLastUpdateCheck {
    final dt = _lastUpdateCheckAt;
    if (dt == null) return 'Never';
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  bool get isUpdateAvailable {
    if (isStoreDistribution) return false;
    final rel = _latestReleaseInfo;
    if (rel == null || rel.isDraft) return false;
    if (rel.isPrerelease && !_includePreReleases) return false;
    final currentSemVer =
        SemVer.tryParse(currentAppVersion) ??
        const SemVer(major: 0, minor: 1, patch: 0);
    return rel.semVer > currentSemVer;
  }

  bool get hasUnacknowledgedUpdate {
    if (isStoreDistribution) return false;
    if (!isUpdateAvailable) return false;
    final rel = _latestReleaseInfo!;
    final skipped = _skippedUpdateVersion != null
        ? SemVer.tryParse(_skippedUpdateVersion!)
        : null;
    if (skipped != null && skipped == rel.semVer) return false;
    return true;
  }

  bool get shouldPromptUpdateDialog =>
      !isStoreDistribution &&
      ((_manualUpdatePromptPending && isUpdateAvailable) ||
          (hasUnacknowledgedUpdate && !_updatePromptDismissedForSession));

  @visibleForTesting
  void setUpdateServiceForTesting(UpdateService service) {
    _updateService = service;
    notifyListeners();
  }

  @visibleForTesting
  Future<void> reloadSettingsForTesting(String configDir) async {
    _configDir = configDir;
    _initialized = true;
    await _loadSettings();
    await _loadHistory();
    await _loadChatHistory();
    await _loadPeerEndpoints();
    notifyListeners();
  }

  Future<void> setCheckUpdatesAutomatically(bool enabled) async {
    _checkUpdatesAutomatically = enabled;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setIncludePreReleases(bool enabled) async {
    if (_includePreReleases == enabled) return;
    _includePreReleases = enabled;
    _updateEtag = null;
    await _saveSettings();
    _syncWindowsTrayState();
    notifyListeners();
  }

  Future<void> skipUpdateVersion(String version) async {
    _skippedUpdateVersion = version.trim();
    _updatePromptDismissedForSession = true;
    _manualUpdatePromptPending = false;
    await _saveSettings();
    _syncWindowsTrayState();
    notifyListeners();
  }

  void dismissUpdatePromptForSession() {
    _updatePromptDismissedForSession = true;
    _manualUpdatePromptPending = false;
    notifyListeners();
  }

  void consumeManualUpdatePrompt() {
    _manualUpdatePromptPending = false;
  }

  /// Runs an automatic background update check if enabled and at least 24 hours
  /// have elapsed since the previous check. Never blocks startup or the UI.
  Future<UpdateCheckResult?> maybeRunAutomaticUpdateCheck({
    DateTime? now,
  }) async {
    if (isStoreDistribution) return null;
    if (!_initialized) return null;
    if (_updateCheckStatus == UpdateCheckStatus.checking) return null;
    if (!UpdateService.shouldRunAutomaticCheck(
      checkAutomaticallyEnabled: _checkUpdatesAutomatically,
      lastCheckedAt: _lastUpdateCheckAt,
      rateLimitResetAt: _updateRateLimitResetAt,
      now: now,
    )) {
      return null;
    }
    return _performUpdateCheck(isManual: false);
  }

  /// Triggers an immediate manual update check ("Check now" button).
  Future<UpdateCheckResult> checkForUpdatesNow() async {
    if (isStoreDistribution) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: DateTime.now().toUtc(),
        message: 'Updates are managed by Microsoft Store.',
      );
    }
    return _performUpdateCheck(isManual: true);
  }

  Future<UpdateCheckResult> _performUpdateCheck({
    required bool isManual,
  }) async {
    if (isStoreDistribution) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: DateTime.now().toUtc(),
        message: 'Updates are managed by Microsoft Store.',
      );
    }
    _updateCheckStatus = UpdateCheckStatus.checking;
    _updateStatusMessage = 'Checking GitHub Releases for updates...';
    notifyListeners();

    final result = await _updateService.checkForUpdates(
      includePreReleases: _includePreReleases,
      cachedEtag: _updateEtag,
      cachedRelease: _latestReleaseInfo,
      skippedVersion: _skippedUpdateVersion,
      rateLimitResetAt: _updateRateLimitResetAt,
      isManual: isManual,
    );

    _updateCheckStatus = result.status;
    _updateStatusMessage = result.message;

    if (result.status != UpdateCheckStatus.error) {
      _lastUpdateCheckAt = result.checkedAt;
    }
    if (result.etag != null) {
      _updateEtag = result.etag;
    }
    if (result.rateLimitResetAt != null) {
      _updateRateLimitResetAt = result.rateLimitResetAt;
    }
    if (result.latestRelease != null) {
      final prevVersion = _latestReleaseInfo?.version;
      _latestReleaseInfo = result.latestRelease;
      if (prevVersion != _latestReleaseInfo!.version) {
        _updatePromptDismissedForSession = false;
      }
    }
    if (isManual && result.isUpdateAvailable) {
      _manualUpdatePromptPending = true;
      _updatePromptDismissedForSession = false;
    }

    await _saveSettings();
    _syncWindowsTrayState();
    notifyListeners();
    return result;
  }

  Future<String> downloadAndVerifyUpdateAsset({
    required ReleaseInfo release,
    required ReleaseAsset asset,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    if (isStoreDistribution) {
      throw UnsupportedError(
        'In-app updates are disabled in the Microsoft Store build.',
      );
    }
    final targetDir =
        (_saveDirectory != null && _saveDirectory!.trim().isNotEmpty)
            ? _saveDirectory!
            : Directory.systemTemp.path;
    return _updateService.downloadAndVerifyAsset(
      release: release,
      asset: asset,
      destinationDirectory: targetDir,
      onProgress: onProgress,
    );
  }

  /// Sanitizes a text preview into a single line with control characters stripped
  /// and truncated to `maxChars` characters. Never logs message content.
  static String sanitizeTextPreview(String raw, {int maxChars = 60}) {
    final buffer = StringBuffer();
    bool prevSpace = false;
    for (final rune in raw.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '\n' || ch == '\r' || ch == '\t' || ch.trim().isEmpty) {
        if (!prevSpace && buffer.isNotEmpty) {
          buffer.write(' ');
          prevSpace = true;
        }
      } else if (rune < 0x20 || (rune >= 0x7F && rune <= 0x9F)) {
        // Strip control characters completely
        continue;
      } else {
        buffer.write(ch);
        prevSpace = false;
      }
    }
    final trimmed = buffer.toString().trim();
    final runes = trimmed.runes.toList();
    if (runes.length <= maxChars) {
      return trimmed;
    }
    final prefix = String.fromCharCodes(runes.take(maxChars)).trimRight();
    return '$prefix...';
  }

  static String formatByteSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1073741824) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    return '${(bytes / 1073741824).toStringAsFixed(2)} GB';
  }

  /// Unwraps a group wire message (`__beside_group_msg__:{...}`) into its
  /// human-readable text and optional group metadata. Returns null if [raw] is
  /// not a group message envelope or cannot be parsed.
  ({String text, String? groupId, String? groupName, Map<String, dynamic>? groupMap})?
      _tryParseGroupMessageEnvelope(String? raw) {
    if (raw == null || !raw.startsWith(_groupMessagePrefix)) return null;
    try {
      final rawJson = raw.substring(_groupMessagePrefix.length);
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final groupMap = (decoded['group'] as Map?)?.cast<String, dynamic>();
      final gid = (decoded['groupId'] as String?) ?? (groupMap?['id'] as String?);
      final gName = (groupMap?['name'] as String?)?.trim();
      final text = decoded['text'] as String? ?? '';
      return (
        text: text,
        groupId: gid,
        groupName: (gName != null && gName.isNotEmpty) ? gName : null,
        groupMap: groupMap,
      );
    } catch (_) {
      return null;
    }
  }

  /// Formats the body of an incoming transfer toast according to privacy settings.
  String formatIncomingToastBody(rust_api.ListenerEvent event) {
    final isText = (event.fileName == 'Direct Message') ||
        (event.fileName?.contains('beside_text_') ?? false) ||
        (event.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);
    if (isText) {
      if (event.message != null && event.message!.startsWith(_groupControlPrefix)) {
        return 'Group sync';
      }
      final groupEnv = _tryParseGroupMessageEnvelope(event.message);
      final displayText = groupEnv?.text ?? event.message ?? '';
      final charCount = groupEnv != null
          ? displayText.runes.length
          : (event.fileSize?.toInt() ?? displayText.runes.length);
      if (_hideMessagePreviews) {
        return groupEnv?.groupName != null
            ? '[${groupEnv!.groupName}] New text message ($charCount chars)'
            : 'New text message ($charCount chars)';
      }
      final preview = sanitizeTextPreview(displayText, maxChars: 60);
      if (preview.isEmpty) {
        return 'New text message ($charCount chars)';
      }
      return groupEnv?.groupName != null
          ? '[${groupEnv!.groupName}] $preview'
          : preview;
    }

    final sizeStr = formatByteSize(event.fileSize?.toInt() ?? 0);
    if (event.isBatch == true) {
      final count = event.batchTotalFiles ?? 1;
      final firstFile = event.fileName ?? 'files';
      if (count <= 1) {
        return '$firstFile ($sizeStr)';
      }
      return '$count files ($sizeStr) — $firstFile';
    }
    return '${event.fileName ?? "File"} ($sizeStr)';
  }

  /// Formats the body of a transfer completion toast according to privacy settings.
  String formatCompletionToastBody({
    required rust_api.ListenerEvent event,
    required bool isText,
    String? messageContent,
  }) {
    if (isText) {
      final rawFallback = messageContent ?? event.message ?? '';
      final groupEnv = _tryParseGroupMessageEnvelope(rawFallback);
      final displayText = groupEnv?.text ?? rawFallback;
      final charCount = displayText.isNotEmpty
          ? displayText.runes.length
          : (event.fileSize?.toInt() ?? 0);
      if (_hideMessagePreviews) {
        return 'New text message ($charCount chars)';
      }
      final preview = sanitizeTextPreview(displayText, maxChars: 60);
      return preview.isNotEmpty ? preview : 'New text message ($charCount chars)';
    }
    final sender = event.peerDeviceName ?? 'Paired Device';
    if (event.isBatch == true) {
      final count = event.batchTotalFiles ?? 1;
      return 'Received $count ${count == 1 ? "file" : "files"} from $sender';
    }
    final fileName = event.fileName ?? 'file';
    return 'Received $fileName from $sender';
  }

  ReceivedTextMessage? _lastReceivedMessage;
  ReceivedTextMessage? get lastReceivedMessage => _lastReceivedMessage;

  void clearLastReceivedMessage() {
    _lastReceivedMessage = null;
    notifyListeners();
  }

  File get _settingsFile => File('$_configDir/settings.json');
  File get _historyFile => File('$_configDir/history.json');
  final List<BesideHistoryItem> _history = [];

  List<BesideHistoryItem> get history => List.unmodifiable(_history);
  List<BesideHistoryItem> get fileHistory =>
      List.unmodifiable(_history.where((i) => i.isFileTransfer));
  List<BesideHistoryItem> get textHistory =>
      List.unmodifiable(_history.where((i) => i.isTextMessage));
  List<BesideHistoryItem> get folderHistory =>
      List.unmodifiable(_history.where((i) => i.isFileTransfer && i.isDirectoryOrBatch));

  static final Map<String, Future<void>> _fileWriteLocks = {};

  Future<void> _safeAtomicWriteString(File file, String content) async {
    final key = file.path;
    final prev = _fileWriteLocks[key] ?? Future.value();
    final completer = Completer<void>();
    _fileWriteLocks[key] = completer.future;

    try {
      await prev;
    } catch (_) {}

    try {
      if (!file.parent.existsSync()) {
        await file.parent.create(recursive: true);
      }
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(content, flush: true);
      try {
        await tmpFile.rename(file.path);
      } catch (e) {
        if (Platform.isWindows) {
          // Another program (antivirus, indexer, explorer) may briefly hold the file; retry once after 100ms
          await Future.delayed(const Duration(milliseconds: 100));
          try {
            await tmpFile.rename(file.path);
            return;
          } catch (_) {}
        }
        // Clean up temporary file so it does not linger; original file is preserved untouched
        try {
          if (tmpFile.existsSync()) await tmpFile.delete();
        } catch (_) {}
        rethrow;
      }
    } finally {
      completer.complete();
      if (identical(_fileWriteLocks[key], completer.future)) {
        _fileWriteLocks.remove(key);
      }
    }
  }

  @visibleForTesting
  Future<void> safeAtomicWriteStringForTesting(File file, String content) =>
      _safeAtomicWriteString(file, content);

  Future<void> _backupAndResetCorruptFile(File file, String fallbackContent) async {
    try {
      if (file.existsSync()) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final corruptPath = '${file.path}.corrupt.$timestamp';
        await file.copy(corruptPath);
        await _safeAtomicWriteString(file, fallbackContent);
        debugPrint('[BesideState] Backed up corrupted file to $corruptPath and reset');
      }
    } catch (e) {
      debugPrint('[BesideState] Failed to backup corrupted file ${file.path}: $e');
    }
  }

  Future<void> _loadHistory() async {
    try {
      if (_configDir != null && _historyFile.existsSync()) {
        dynamic decoded;
        try {
          final content = await _historyFile.readAsString();
          decoded = jsonDecode(content);
          if (decoded is! List) {
            throw const FormatException('History JSON root is not a list');
          }
        } catch (e) {
          debugPrint('[BesideState] Corrupted history.json detected: $e');
          await _backupAndResetCorruptFile(_historyFile, '[]');
          decoded = [];
        }

        if (decoded is List) {
          _history.clear();
          for (final item in decoded) {
            try {
              if (item is Map<String, dynamic>) {
                final title = item['title'] as String?;
                if (title != null && title.trim().isNotEmpty) {
                  _history.add(BesideHistoryItem.fromJson(item));
                }
              }
            } catch (_) {
              // Skip malformed individual entries
            }
          }
          if (_history.length > BesideConstants.maxHistoryItems) {
            _history.removeRange(BesideConstants.maxHistoryItems, _history.length);
          }
          _history.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[BesideState] Error loading history: $e');
    }
  }

  Future<void> _saveHistory() async {
    try {
      if (_configDir != null) {
        final jsonList = _history.map((e) => e.toPersistedJson()).toList();
        await _safeAtomicWriteString(_historyFile, jsonEncode(jsonList));
      }
    } catch (e) {
      debugPrint('[BesideState] Error saving history: $e');
    }
  }

  // ==========================================
  // CHAT & CONVERSATION MANAGEMENT
  // ==========================================
  File get _chatHistoryFile => File('$_configDir/chat_messages.json');
  final Map<String, List<ChatMessage>> _chatMessages = {};
  final Map<String, int> _unreadChatCounts = {};

  int get totalUnreadChatCount => _unreadChatCounts.values.fold(0, (a, b) => a + b);

  int unreadCountForPeer(String fp) => _unreadChatCounts[_normalizeFp(fp)] ?? 0;

  void markChatAsRead(String fp) {
    final norm = _normalizeFp(fp);
    if ((_unreadChatCounts[norm] ?? 0) > 0) {
      _unreadChatCounts[norm] = 0;
      notifyListeners();
      unawaited(_saveChatHistory());
    }
  }

  List<ChatMessage> getChatMessages(String fp) {
    final norm = _normalizeFp(fp);
    return List.unmodifiable(_chatMessages[norm] ?? const []);
  }

  List<ChatMessage> getPagedChatMessages(String fp, {int page = 0, int pageSize = 30}) {
    final all = getChatMessages(fp);
    if (all.isEmpty) return const [];
    final total = all.length;
    final end = total - (page * pageSize);
    if (end <= 0) return const [];
    final start = (end - pageSize).clamp(0, total);
    return all.sublist(start, end);
  }

  List<String> get conversationFingerprints {
    final fps = _chatMessages.keys.toList();
    fps.sort((a, b) {
      final lastA = _chatMessages[a]?.lastOrNull?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      final lastB = _chatMessages[b]?.lastOrNull?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      return lastB.compareTo(lastA);
    });
    return fps;
  }

  ChatMessage? getLastMessageForPeer(String fp) {
    final list = _chatMessages[_normalizeFp(fp)];
    return list?.isNotEmpty == true ? list!.last : null;
  }

  Future<void> _loadChatHistory() async {
    try {
      if (_configDir != null && _chatHistoryFile.existsSync()) {
        dynamic decoded;
        try {
          final content = await _chatHistoryFile.readAsString();
          decoded = jsonDecode(content);
          if (decoded is! Map<String, dynamic> && decoded is! List) {
            throw const FormatException('Chat history JSON root is neither an object nor a list');
          }
        } catch (e) {
          debugPrint('[BesideState] Corrupted chat_messages.json detected: $e');
          await _backupAndResetCorruptFile(_chatHistoryFile, '{"messages":[],"unreadCounts":{}}');
          decoded = {'messages': [], 'unreadCounts': {}};
        }

        if (decoded is Map<String, dynamic>) {
          _chatMessages.clear();
          _unreadChatCounts.clear();
          final rawMsgs = decoded['messages'];
          if (rawMsgs is List) {
            for (final item in rawMsgs) {
              if (item is Map<String, dynamic>) {
                final msg = ChatMessage.fromJson(item);
                final norm = _normalizeFp(msg.conversationFingerprint);
                _chatMessages.putIfAbsent(norm, () => []).add(msg);
              }
            }
          }
          final rawUnread = decoded['unreadCounts'];
          if (rawUnread is Map<String, dynamic>) {
            rawUnread.forEach((k, v) {
              if (v is num) {
                _unreadChatCounts[_normalizeFp(k)] = v.toInt();
              }
            });
          }
          for (final list in _chatMessages.values) {
            list.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            if (list.length > BesideConstants.maxChatMessagesPerPeer) {
              list.removeRange(0, list.length - BesideConstants.maxChatMessagesPerPeer);
            }
          }
          notifyListeners();
        } else if (decoded is List) {
          _chatMessages.clear();
          for (final item in decoded) {
            try {
              if (item is Map<String, dynamic>) {
                final msg = ChatMessage.fromJson(item);
                final norm = _normalizeFp(msg.conversationFingerprint);
                _chatMessages.putIfAbsent(norm, () => []).add(msg);
              }
            } catch (_) {}
          }
          for (final list in _chatMessages.values) {
            list.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            if (list.length > BesideConstants.maxChatMessagesPerPeer) {
              list.removeRange(0, list.length - BesideConstants.maxChatMessagesPerPeer);
            }
          }
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[BesideState] Error loading chat history: $e');
    }
  }

  Future<void> _saveChatHistory() async {
    try {
      if (_configDir != null) {
        final all = <Map<String, dynamic>>[];
        for (final list in _chatMessages.values) {
          all.addAll(list.map((m) => m.toJson()));
        }
        final payload = {
          'messages': all,
          'unreadCounts': _unreadChatCounts,
        };
        await _safeAtomicWriteString(_chatHistoryFile, jsonEncode(payload));
      }
    } catch (e) {
      debugPrint('[BesideState] Error saving chat history: $e');
    }
  }

  @visibleForTesting
  Future<void> saveChatHistoryForTesting() => _saveChatHistory();

  void addChatMessage(ChatMessage message) {
    final norm = _normalizeFp(message.conversationFingerprint);
    final list = _chatMessages.putIfAbsent(norm, () => []);
    final idx = list.indexWhere((m) => m.id == message.id);
    if (idx >= 0) {
      list[idx] = message;
    } else {
      list.add(message);
      if (!message.isOutgoing) {
        _unreadChatCounts[norm] = (_unreadChatCounts[norm] ?? 0) + 1;
      }
    }
    list.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    if (list.length > BesideConstants.maxChatMessagesPerPeer) {
      list.removeRange(0, list.length - BesideConstants.maxChatMessagesPerPeer);
    }
    notifyListeners();
    unawaited(_saveChatHistory());
  }

  void updateChatMessage(String conversationFp, String id, void Function(ChatMessage) update) {
    final norm = _normalizeFp(conversationFp);
    final list = _chatMessages[norm];
    if (list != null) {
      final idx = list.indexWhere((m) => m.id == id);
      if (idx >= 0) {
        update(list[idx]);
        notifyListeners();
        unawaited(_saveChatHistory());
      }
    }
  }

  Future<void> deleteChatMessage(
    String conversationFp,
    String id, {
    bool deleteFileFromDisk = false,
  }) async {
    final norm = _normalizeFp(conversationFp);
    final list = _chatMessages[norm];
    if (list == null) return;
    final idx = list.indexWhere((m) => m.id == id);
    if (idx < 0) return;
    final msg = list[idx];
    if (deleteFileFromDisk &&
        !msg.isOutgoing &&
        msg.filePath != null &&
        msg.filePath!.trim().isNotEmpty) {
      await _deleteDiskFileOrFolder(msg.filePath!, isFolder: msg.isFolder);
    }
    list.removeAt(idx);
    if (list.isEmpty) {
      _chatMessages.remove(norm);
      _unreadChatCounts.remove(norm);
    }
    notifyListeners();
    await _saveChatHistory();
  }

  Future<void> clearChatForPeer(
    String fingerprint, {
    bool deleteFilesFromDisk = false,
  }) async {
    final norm = _normalizeFp(fingerprint);
    if (norm.isEmpty) return;
    final list = _chatMessages[norm];
    if (deleteFilesFromDisk && list != null) {
      for (final msg in List.of(list)) {
        if (!msg.isOutgoing &&
            msg.filePath != null &&
            msg.filePath!.trim().isNotEmpty) {
          await _deleteDiskFileOrFolder(msg.filePath!, isFolder: msg.isFolder);
        }
      }
    }
    _chatMessages.remove(norm);
    _unreadChatCounts.remove(norm);
    notifyListeners();
    await _saveChatHistory();
  }

  Future<void> clearAllChats({
    bool deleteFilesFromDisk = false,
  }) async {
    if (deleteFilesFromDisk) {
      for (final list in _chatMessages.values.toList()) {
        for (final msg in List.of(list)) {
          if (!msg.isOutgoing &&
              msg.filePath != null &&
              msg.filePath!.trim().isNotEmpty) {
            await _deleteDiskFileOrFolder(msg.filePath!, isFolder: msg.isFolder);
          }
        }
      }
    }
    _chatMessages.clear();
    _unreadChatCounts.clear();
    notifyListeners();
    await _saveChatHistory();
  }

  List<ChatMessage> searchChatMessages(String fp, String query) {
    final norm = _normalizeFp(fp);
    final list = _chatMessages[norm] ?? const [];
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((m) {
      final textMatch = m.text?.toLowerCase().contains(q) ?? false;
      final fileMatch = m.fileName?.toLowerCase().contains(q) ?? false;
      return textMatch || fileMatch;
    }).toList();
  }

  List<ChatMessage> getSharedFilesForPeer(String fp, {String filter = 'all'}) {
    final norm = _normalizeFp(fp);
    final list = (_chatMessages[norm] ?? const []).where((m) => m.isFileTransfer).toList();
    switch (filter.toLowerCase()) {
      case 'sent':
        return list.where((m) => m.isOutgoing).toList();
      case 'received':
        return list.where((m) => !m.isOutgoing).toList();
      case 'photos':
        return list.where((m) => m.isImage).toList();
      case 'documents':
        return list.where((m) {
          final ext = (m.fileName ?? '').split('.').last.toLowerCase();
          return ext == 'pdf' || ext == 'doc' || ext == 'docx' || ext == 'txt' || ext == 'md';
        }).toList();
      case 'folders':
        return list.where((m) => m.isFolder).toList();
      case 'other':
        return list.where((m) => !m.isImage && !m.isFolder).toList();
      case 'all':
      default:
        return list;
    }
  }

  String? resolveBestPeerEndpoint(rust_api.DiscoveredPeerCard peer) {
    if (peer.endpoints.isNotEmpty) {
      final first = peer.endpoints.firstWhere((e) => !e.startsWith('127.0.0.1'), orElse: () => peer.endpoints.first);
      if (first.isNotEmpty) return first;
    }
    if (peer.addresses.isNotEmpty) {
      final addr = peer.addresses.firstWhere((a) => a != '127.0.0.1', orElse: () => peer.addresses.first);
      final port = peer.port > 0 ? peer.port : 61734;
      return '$addr:$port';
    }
    final cached = _peerEndpointCache[_normalizeFp(peer.fingerprint)];
    if (cached != null && cached.addresses.isNotEmpty) {
      final addr = cached.addresses.firstWhere((a) => a != '127.0.0.1', orElse: () => cached.addresses.first);
      final port = cached.port > 0 ? cached.port : 61734;
      return '$addr:$port';
    }
    return null;
  }

  Future<ChatMessage> sendChatTextMessage({
    required rust_api.DiscoveredPeerCard peer,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Message text cannot be empty');
    }
    final normFp = _normalizeFp(peer.fingerprint);
    final msgId = BesideId.generate('msg');
    final totalBytes = utf8.encode(trimmed).length;
    final chatMsg = ChatMessage(
      id: msgId,
      conversationFingerprint: normFp,
      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
      isOutgoing: true,
      timestamp: DateTime.now(),
      type: ChatMessageType.text,
      text: trimmed,
      fileSize: totalBytes,
      status: ChatMessageStatus.sending,
      transferId: msgId,
    );

    addChatMessage(chatMsg);

    final resolvedAddr = resolveBestPeerEndpoint(peer);
    if (resolvedAddr == null || resolvedAddr.isEmpty) {
      updateChatMessage(normFp, msgId, (m) {
        m.status = ChatMessageStatus.pending;
        m.errorMessage = 'Device is not reachable on this network';
      });
      unawaited(addHistoryItem(BesideHistoryItem(
        id: BesideId.generate('tx'),
        type: HistoryType.text,
        isOutgoing: true,
        peerName: peer.deviceName,
        peerFingerprint: normFp,
        title: trimmed.length > 45 ? '${trimmed.substring(0, 45)}...' : trimmed,
        content: trimmed,
        totalBytes: totalBytes,
        isSuccess: false,
        error: 'Device is not reachable on this network',
        timestamp: DateTime.now(),
      )));
      return chatMsg;
    }

    if (_configDir == null) {
      updateChatMessage(normFp, msgId, (m) {
        m.status = ChatMessageStatus.failed;
        m.errorMessage = 'Closr core not initialized';
      });
      unawaited(addHistoryItem(BesideHistoryItem(
        id: BesideId.generate('tx'),
        type: HistoryType.text,
        isOutgoing: true,
        peerName: peer.deviceName,
        peerFingerprint: normFp,
        title: trimmed.length > 45 ? '${trimmed.substring(0, 45)}...' : trimmed,
        content: trimmed,
        totalBytes: totalBytes,
        isSuccess: false,
        error: 'Closr core not initialized',
        timestamp: DateTime.now(),
      )));
      return chatMsg;
    }

    final item = rust_api.AppBatchSendItem(
      localPath: trimmed,
      relpath: '__beside_native_text__',
    );

    startSendJob(
      peerAddr: resolvedAddr,
      peer: peer,
      items: [item],
      totalBytes: totalBytes,
      isTextMessage: true,
      textMessageContent: trimmed,
      onProgress: (event) {
        switch (event.eventType) {
          case rust_api.BatchProgressEventType.connecting:
            updateChatMessage(normFp, msgId, (m) => m.status = ChatMessageStatus.sending);
            break;
          case rust_api.BatchProgressEventType.waitingForApproval:
            updateChatMessage(normFp, msgId, (m) => m.status = ChatMessageStatus.waitingApproval);
            break;
          case rust_api.BatchProgressEventType.transferring:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.sending;
              m.progress = 0.5;
            });
            break;
          case rust_api.BatchProgressEventType.success:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.delivered;
              m.progress = 1.0;
            });
            break;
          case rust_api.BatchProgressEventType.failed:
          case rust_api.BatchProgressEventType.cancelled:
          case rust_api.BatchProgressEventType.declined:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.failed;
              m.errorMessage = event.error ?? event.message ?? 'Delivery failed';
            });
            break;
          default:
            break;
        }
      },
    );

    return chatMsg;
  }

  Future<void> retryChatMessage(ChatMessage message, rust_api.DiscoveredPeerCard peer) async {
    if (message.isFileTransfer) {
      await _retryChatFileMessage(message, peer);
      return;
    }
    if (message.isTextMessage && message.text != null) {
      final normFp = _normalizeFp(peer.fingerprint);
      updateChatMessage(normFp, message.id, (m) {
        m.status = ChatMessageStatus.sending;
        m.errorMessage = null;
      });

      final resolvedAddr = resolveBestPeerEndpoint(peer);
      if (resolvedAddr == null || resolvedAddr.isEmpty) {
        updateChatMessage(normFp, message.id, (m) {
          m.status = ChatMessageStatus.pending;
          m.errorMessage = 'Device is not reachable on this network';
        });
        unawaited(addHistoryItem(BesideHistoryItem(
          id: BesideId.generate('tx'),
          type: HistoryType.text,
          isOutgoing: true,
          peerName: peer.deviceName,
          peerFingerprint: normFp,
          title: message.text!.length > 45 ? '${message.text!.substring(0, 45)}...' : message.text!,
          content: message.text,
          totalBytes: message.fileSize,
          isSuccess: false,
          error: 'Device is not reachable on this network',
          timestamp: DateTime.now(),
        )));
        return;
      }

      if (_configDir == null) {
        updateChatMessage(normFp, message.id, (m) {
          m.status = ChatMessageStatus.failed;
          m.errorMessage = 'Closr core not initialized';
        });
        unawaited(addHistoryItem(BesideHistoryItem(
          id: BesideId.generate('tx'),
          type: HistoryType.text,
          isOutgoing: true,
          peerName: peer.deviceName,
          peerFingerprint: normFp,
          title: message.text!.length > 45 ? '${message.text!.substring(0, 45)}...' : message.text!,
          content: message.text,
          totalBytes: message.fileSize,
          isSuccess: false,
          error: 'Closr core not initialized',
          timestamp: DateTime.now(),
        )));
        return;
      }

      final item = rust_api.AppBatchSendItem(
        localPath: message.text!,
        relpath: '__beside_native_text__',
      );

      startSendJob(
        peerAddr: resolvedAddr,
        peer: peer,
        items: [item],
        totalBytes: message.fileSize,
        isTextMessage: true,
        textMessageContent: message.text,
        onProgress: (event) {
          switch (event.eventType) {
            case rust_api.BatchProgressEventType.success:
              updateChatMessage(normFp, message.id, (m) {
                m.status = ChatMessageStatus.delivered;
                m.progress = 1.0;
              });
              break;
            case rust_api.BatchProgressEventType.failed:
            case rust_api.BatchProgressEventType.cancelled:
            case rust_api.BatchProgressEventType.declined:
              updateChatMessage(normFp, message.id, (m) {
                m.status = ChatMessageStatus.failed;
                m.errorMessage = event.error ?? event.message ?? 'Retry failed';
              });
              break;
            default:
              break;
          }
        },
      );
    }
  }

  Future<ChatMessage> sendChatFiles({
    required rust_api.DiscoveredPeerCard peer,
    required List<rust_api.AppBatchSendItem> items,
    bool isFolder = false,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Items cannot be empty');
    }
    final normFp = _normalizeFp(peer.fingerprint);
    final msgId = BesideId.generate('msg');
    final totalBytes = items.fold<int>(0, (sum, i) {
      try {
        final f = File(i.localPath);
        return sum + (f.existsSync() ? f.lengthSync() : 0);
      } catch (_) {
        return sum;
      }
    });

    final isAllImages = items.every((i) {
      final name = i.relpath.toLowerCase();
      return name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.png') || name.endsWith('.webp') || name.endsWith('.gif');
    });

    final type = isFolder
        ? ChatMessageType.folder
        : (isAllImages ? ChatMessageType.photo : ChatMessageType.file);

    final title = isFolder
        ? (items.isNotEmpty ? items.first.relpath.split(Platform.pathSeparator).first : 'Folder')
        : (items.length > 1 ? '${items.length} files' : items.first.relpath);

    final chatMsg = ChatMessage(
      id: msgId,
      conversationFingerprint: normFp,
      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
      isOutgoing: true,
      timestamp: DateTime.now(),
      type: type,
      fileName: title,
      filePath: items.isNotEmpty ? items.first.localPath : null,
      fileSize: totalBytes,
      isFolder: isFolder,
      fileCount: items.length,
      status: ChatMessageStatus.transferring,
      progress: 0.0,
      transferId: msgId,
    );

    addChatMessage(chatMsg);

    final resolvedAddr = resolveBestPeerEndpoint(peer);
    if (resolvedAddr == null || resolvedAddr.isEmpty) {
      updateChatMessage(normFp, msgId, (m) {
        m.status = ChatMessageStatus.pending;
        m.errorMessage = 'Device is not reachable on this network';
      });
      unawaited(addHistoryItem(BesideHistoryItem(
        id: BesideId.generate('tx'),
        type: HistoryType.file,
        isOutgoing: true,
        peerName: peer.deviceName,
        peerFingerprint: normFp,
        title: title,
        filePath: items.isNotEmpty ? items.first.localPath : null,
        isFolder: isFolder,
        totalBytes: totalBytes,
        isSuccess: false,
        error: 'Device is not reachable on this network',
        timestamp: DateTime.now(),
      )));
      return chatMsg;
    }

    if (_configDir == null) {
      updateChatMessage(normFp, msgId, (m) {
        m.status = ChatMessageStatus.failed;
        m.errorMessage = 'Closr core not initialized';
      });
      unawaited(addHistoryItem(BesideHistoryItem(
        id: BesideId.generate('tx'),
        type: HistoryType.file,
        isOutgoing: true,
        peerName: peer.deviceName,
        peerFingerprint: normFp,
        title: title,
        filePath: items.isNotEmpty ? items.first.localPath : null,
        isFolder: isFolder,
        totalBytes: totalBytes,
        isSuccess: false,
        error: 'Closr core not initialized',
        timestamp: DateTime.now(),
      )));
      return chatMsg;
    }

    _chatRetryItems[msgId] = List.of(items);
    _startChatFileSend(
      normFp: normFp,
      msgId: msgId,
      peer: peer,
      peerAddr: resolvedAddr,
      items: items,
      totalBytes: totalBytes,
    );

    return chatMsg;
  }

  /// Original items of outgoing chat file messages, kept for this session so a failed
  /// transfer can be retried with exactly the same files.
  final Map<String, List<rust_api.AppBatchSendItem>> _chatRetryItems = {};

  /// Starts the actual send for a chat file message and maps progress events onto it.
  void _startChatFileSend({
    required String normFp,
    required String msgId,
    required rust_api.DiscoveredPeerCard peer,
    required String peerAddr,
    required List<rust_api.AppBatchSendItem> items,
    required int totalBytes,
  }) {
    startSendJob(
      peerAddr: peerAddr,
      peer: peer,
      items: items,
      totalBytes: totalBytes,
      onProgress: (event) {
        if (event.transferId != null && event.transferId!.isNotEmpty) {
          final realTid = event.transferId!;
          _msgIdToTransferId[msgId] = realTid;
          _transferIdToMsgId[realTid] = msgId;
          updateChatMessage(normFp, msgId, (m) {
            m.transferId = realTid;
          });
        }
        switch (event.eventType) {
          case rust_api.BatchProgressEventType.connecting:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.sending;
            });
            break;
          case rust_api.BatchProgressEventType.waitingForApproval:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.waitingApproval;
            });
            break;
          case rust_api.BatchProgressEventType.transferring:
            final transferred = event.batchBytesTransferred?.toInt() ?? 0;
            final total = event.batchTotalBytes?.toInt() ?? totalBytes;
            final pct = (total > 0) ? (transferred / total).clamp(0.0, 1.0) : 0.0;
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.transferring;
              m.progress = pct;
              m.speedMbps = event.speedMbps ?? 0.0;
            });
            break;
          case rust_api.BatchProgressEventType.success:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.delivered;
              m.progress = 1.0;
              m.speedMbps = 0.0;
              m.errorMessage = null;
            });
            break;
          case rust_api.BatchProgressEventType.cancelled:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.cancelled;
              m.errorMessage = 'Transfer cancelled';
              m.progress = 0.0;
              m.speedMbps = 0.0;
            });
            break;
          case rust_api.BatchProgressEventType.declined:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.declined;
              m.errorMessage = event.message ?? 'Transfer was declined by recipient';
              m.progress = 0.0;
              m.speedMbps = 0.0;
            });
            break;
          case rust_api.BatchProgressEventType.failed:
            updateChatMessage(normFp, msgId, (m) {
              m.status = ChatMessageStatus.failed;
              m.errorMessage = event.error ?? event.message ?? 'Transfer failed';
              m.speedMbps = 0.0;
            });
            break;
          default:
            break;
        }
      },
    );
  }

  /// Re-sends a failed outgoing file/folder/photo message, reusing the same chat bubble.
  Future<void> _retryChatFileMessage(ChatMessage message, rust_api.DiscoveredPeerCard peer) async {
    final normFp = _normalizeFp(peer.fingerprint);

    void fail(String reason) {
      updateChatMessage(normFp, message.id, (m) {
        m.status = ChatMessageStatus.failed;
        m.errorMessage = reason;
        m.progress = 0.0;
        m.speedMbps = 0.0;
      });
    }

    var items = _chatRetryItems[message.id];
    if (items == null) {
      // Items are only kept in memory; after a restart we can still retry a single file/folder.
      final path = message.filePath;
      if (path != null && path.isNotEmpty && message.fileCount <= 1) {
        final name = (message.fileName != null && message.fileName!.isNotEmpty)
            ? message.fileName!
            : path.split(RegExp(r'[\\/]')).last;
        items = [rust_api.AppBatchSendItem(localPath: path, relpath: name)];
      }
    }
    if (items == null || items.isEmpty) {
      fail('Original files are no longer available. Please send them again.');
      return;
    }

    final missing = items.any((i) =>
        !File(i.localPath).existsSync() && !Directory(i.localPath).existsSync());
    if (missing) {
      fail('File was moved or deleted. Please send it again.');
      return;
    }

    final resolvedAddr = resolveBestPeerEndpoint(peer);
    if (resolvedAddr == null || resolvedAddr.isEmpty) {
      fail('Device is not reachable on this network');
      return;
    }
    if (_configDir == null) {
      fail('Closr core not initialized');
      return;
    }

    _chatRetryItems[message.id] = items;
    _msgIdToTransferId.remove(message.id);
    updateChatMessage(normFp, message.id, (m) {
      m.status = ChatMessageStatus.transferring;
      m.errorMessage = null;
      m.progress = 0.0;
      m.speedMbps = 0.0;
      m.transferId = message.id;
    });

    _startChatFileSend(
      normFp: normFp,
      msgId: message.id,
      peer: peer,
      peerAddr: resolvedAddr,
      items: items,
      totalBytes: message.fileSize,
    );
  }

  void _flushPendingChatMessages(String fp, rust_api.DiscoveredPeerCard peer) {
    final norm = _normalizeFp(fp);
    final pending = (_chatMessages[norm] ?? const [])
        // Only text is auto-flushed: files run through the single active send job, so
        // several flushed in a loop would starve each other's progress stream.
        .where((m) => m.status == ChatMessageStatus.pending && m.isTextMessage)
        .toList();
    for (final msg in pending) {
      retryChatMessage(msg, peer);
    }
  }

  PeerEndpointCacheEntry? peerEndpointCacheEntry(String fp) =>
      _peerEndpointCache[_normalizeFp(fp)];

  Future<void> respondToTransfer(String transferId, bool accept) =>
      confirmIncomingTransfer(transferId, accept);

  File get _peerEndpointsFile => File('$_configDir/peer_endpoints.json');
  final Map<String, PeerEndpointCacheEntry> _peerEndpointCache = {};
  final Set<String> _sessionSeenFingerprints = {};
  Future<bool> Function(String addr)? _customEndpointProber;
  bool _isProbingManualPeers = false;

  @visibleForTesting
  void setEndpointProberForTesting(Future<bool> Function(String addr)? prober) {
    _customEndpointProber = prober;
  }

  Future<bool> _probeEndpoint(String addr) async {
    if (_customEndpointProber != null) {
      return await _customEndpointProber!(addr);
    }
    try {
      return await rust_api.probeEndpoint(addr: addr);
    } catch (_) {
      return false;
    }
  }

  Future<rust_api.DiscoveredPeerCard?> _probeAndResolvePeerCard(
    rust_api.DiscoveredPeerCard peer,
  ) async {
    final validAddresses = peer.addresses
        .where((a) => a.trim().isNotEmpty && a.trim() != '127.0.0.1')
        .toList();
    final primaryEndpoint = peer.endpoints.isNotEmpty
        ? peer.endpoints.first
        : (validAddresses.isNotEmpty ? '${validAddresses.first}:${peer.port}' : null);
    if (primaryEndpoint == null || primaryEndpoint.startsWith('127.0.0.1:')) {
      return null;
    }
    if (await _probeEndpoint(primaryEndpoint)) {
      return peer;
    }
    if (validAddresses.isNotEmpty && peer.port != 61734) {
      final fallbackEndpoint = '${validAddresses.first}:61734';
      if (await _probeEndpoint(fallbackEndpoint)) {
        return rust_api.DiscoveredPeerCard(
          instanceName: peer.instanceName,
          deviceName: peer.deviceName,
          fingerprint: peer.fingerprint,
          addresses: validAddresses,
          port: 61734,
          pairingOpen: peer.pairingOpen,
          isTrusted: peer.isTrusted,
          deviceType: peer.deviceType,
          endpoints: [fallbackEndpoint],
        );
      }
    }
    return null;
  }

  Future<void> _fallbackToManualIfReachable(
    rust_api.DiscoveredPeerCard removed,
  ) async {
    final fp = _normalizeFp(removed.fingerprint);
    if (_isPlaceholderFingerprint(fp) || _peers.containsKey(fp)) return;
    final isTrusted = removed.isTrusted ||
        _trustedPeers.any((t) => _normalizeFp(t.fingerprint) == fp);
    final resolved = await _probeAndResolvePeerCard(
      rust_api.DiscoveredPeerCard(
        instanceName: removed.instanceName,
        deviceName: removed.deviceName,
        fingerprint: fp,
        addresses: removed.addresses,
        port: removed.port,
        pairingOpen: removed.pairingOpen,
        isTrusted: isTrusted,
        deviceType: removed.deviceType,
        endpoints: removed.endpoints,
      ),
    );
    if (resolved != null && !_peers.containsKey(fp)) {
      _manualPeers[fp] = resolved;
      notifyListeners();
    }
  }

  Future<void> _pruneUnreachableManualPeers() async {
    if (_isProbingManualPeers || _manualPeers.isEmpty) return;
    _isProbingManualPeers = true;
    try {
      var changed = false;
      final manualEntries = _manualPeers.entries.toList();
      for (final entry in manualEntries) {
        final peer = entry.value;
        final resolved = await _probeAndResolvePeerCard(peer);
        if (!_manualPeers.containsKey(entry.key)) continue;
        if (resolved == null) {
          _manualPeers.remove(entry.key);
          changed = true;
        } else if (resolved.port != peer.port) {
          _manualPeers[entry.key] = resolved;
          changed = true;
        }
      }
      if (changed) {
        notifyListeners();
      }
    } finally {
      _isProbingManualPeers = false;
    }
  }

  final Set<String> _livenessProbeInFlight = <String>{};

  /// Actively probes a peer's reachability (used by ChatScreen so going offline
  /// or coming back online updates the status indicator within seconds).
  Future<void> probePeerLiveness(String fingerprint) async {
    final fp = _normalizeFp(fingerprint);
    if (fp.isEmpty || _livenessProbeInFlight.contains(fp)) return;
    _livenessProbeInFlight.add(fp);
    try {
      rust_api.DiscoveredPeerCard? candidate = _peers[fp] ?? _manualPeers[fp];
      if (candidate == null) {
        final cached = _peerEndpointCache[fp];
        if (cached == null || cached.endpoints.isEmpty) return;
        candidate = rust_api.DiscoveredPeerCard(
          instanceName: cached.deviceName,
          deviceName: cached.deviceName,
          fingerprint: fp,
          addresses: cached.addresses,
          port: cached.port,
          pairingOpen: false,
          isTrusted: _trustedPeers.any((t) => _normalizeFp(t.fingerprint) == fp),
          deviceType: cached.deviceType,
          endpoints: cached.endpoints,
        );
      }
      final resolved = await _probeAndResolvePeerCard(candidate);
      if (resolved == null) {
        final key = _peerKey(candidate);
        final removedManual =
            _manualPeers.remove(key) != null || _manualPeers.remove(fp) != null;
        final removedDiscovered = _peers.remove(fp) != null;
        if (removedManual || removedDiscovered) {
          notifyListeners();
        }
      } else {
        final wasOnline = _peers.containsKey(fp) || _manualPeers.containsKey(fp);
        if (!wasOnline) {
          _manualPeers[fp] = resolved;
          notifyListeners();
        }
      }
    } finally {
      _livenessProbeInFlight.remove(fp);
    }
  }

  Future<void> _prunePeerIfUnreachable(rust_api.DiscoveredPeerCard peer) async {
    final resolved = await _probeAndResolvePeerCard(peer);
    if (resolved == null) {
      final key = _peerKey(peer);
      final fp = _normalizeFp(peer.fingerprint);
      final removedManual =
          _manualPeers.remove(key) != null || _manualPeers.remove(fp) != null;
      final removedDiscovered = _peers.remove(fp) != null;
      if (removedManual || removedDiscovered) {
        notifyListeners();
      }
    }
  }

  bool _prunePeerEndpointCache({DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    final cutoff = currentTime.subtract(BesideConstants.peerEndpointCacheTtl);
    final trustedFps = _trustedPeers.map((p) => _normalizeFp(p.fingerprint)).toSet();
    var removedAny = false;

    final expiredKeys = _peerEndpointCache.entries
        .where((e) => !trustedFps.contains(e.key) && e.value.lastSeen.isBefore(cutoff))
        .map((e) => e.key)
        .toList();
    for (final k in expiredKeys) {
      _peerEndpointCache.remove(k);
      removedAny = true;
    }

    if (_peerEndpointCache.length > BesideConstants.maxPeerEndpointCacheEntries) {
      final sortedEntries = _peerEndpointCache.entries.toList()
        ..sort((a, b) {
          final aTrusted = trustedFps.contains(a.key) ? 1 : 0;
          final bTrusted = trustedFps.contains(b.key) ? 1 : 0;
          if (aTrusted != bTrusted) return aTrusted.compareTo(bTrusted);
          return a.value.lastSeen.compareTo(b.value.lastSeen);
        });
      final excessCount =
          _peerEndpointCache.length - BesideConstants.maxPeerEndpointCacheEntries;
      for (var i = 0; i < excessCount; i++) {
        _peerEndpointCache.remove(sortedEntries[i].key);
        removedAny = true;
      }
    }
    return removedAny;
  }

  @visibleForTesting
  Map<String, PeerEndpointCacheEntry> get peerEndpointCacheForTesting =>
      Map.unmodifiable(_peerEndpointCache);

  @visibleForTesting
  void putPeerEndpointCacheEntryForTesting(PeerEndpointCacheEntry entry) {
    final norm = _normalizeFp(entry.fingerprint);
    _peerEndpointCache[norm] = PeerEndpointCacheEntry(
      fingerprint: norm,
      deviceName: entry.deviceName,
      addresses: entry.addresses,
      port: entry.port,
      endpoints: entry.endpoints,
      deviceType: entry.deviceType,
      lastSeen: entry.lastSeen,
    );
  }

  @visibleForTesting
  bool prunePeerEndpointCacheForTesting({DateTime? now}) =>
      _prunePeerEndpointCache(now: now);

  @visibleForTesting
  Set<String> get sessionSeenFingerprintsForTesting =>
      Set.unmodifiable(_sessionSeenFingerprints);

  Future<void> _loadPeerEndpoints() async {
    try {
      if (_configDir != null && _peerEndpointsFile.existsSync()) {
        final content = await _peerEndpointsFile.readAsString();
        final dynamic decoded = jsonDecode(content);
        if (decoded is Map<String, dynamic>) {
          _peerEndpointCache.clear();
          var cleanedCorrupt = false;
          decoded.forEach((key, val) {
            if (val is Map<String, dynamic>) {
              final normKey = _normalizeFp(key);
              final entry = PeerEndpointCacheEntry.fromJson(val);
              final validAddrs = entry.addresses
                  .where((a) => a.trim().isNotEmpty && a.trim() != '127.0.0.1')
                  .toList();
              if (validAddrs.isNotEmpty) {
                _peerEndpointCache[normKey] = PeerEndpointCacheEntry(
                  fingerprint: normKey,
                  deviceName: entry.deviceName,
                  addresses: validAddrs,
                  port: entry.port > 0 ? entry.port : 61734,
                  endpoints: entry.endpoints
                      .where((e) => !e.startsWith('127.0.0.1:'))
                      .toList(),
                  deviceType: entry.deviceType,
                  lastSeen: entry.lastSeen,
                );
              } else {
                cleanedCorrupt = true;
              }
            }
          });
          if (_prunePeerEndpointCache()) {
            cleanedCorrupt = true;
          }
          if (cleanedCorrupt) {
            unawaited(_savePeerEndpoints());
          }
        }
      }
      await _probeCachedTrustedPeers();
    } catch (e) {
      debugPrint('[BesideState] Error loading peer endpoints: $e');
    }
  }

  Future<void> _probeCachedTrustedPeers() async {
    var changed = false;
    for (final t in _trustedPeers.toList()) {
      final fp = _normalizeFp(t.fingerprint);
      if (_peers.containsKey(fp)) continue;
      final cached = _peerEndpointCache[fp];
      if (cached == null) continue;
      final validAddresses = cached.addresses
          .where((a) => a.trim().isNotEmpty && a.trim() != '127.0.0.1')
          .toList();
      if (validAddresses.isEmpty && cached.endpoints.isEmpty) continue;
      final effectivePort = cached.port > 0 ? cached.port : 61734;
      final candidate = rust_api.DiscoveredPeerCard(
        instanceName: t.deviceName,
        deviceName: t.deviceName,
        fingerprint: fp,
        addresses: validAddresses,
        port: effectivePort,
        pairingOpen: false,
        isTrusted: true,
        deviceType: cached.deviceType,
        endpoints: cached.endpoints.isNotEmpty
            ? cached.endpoints
            : validAddresses.map((a) => '$a:$effectivePort').toList(),
      );
      final resolved = await _probeAndResolvePeerCard(candidate);
      if (_peers.containsKey(fp)) continue;
      if (resolved != null) {
        _manualPeers[fp] = resolved;
        changed = true;
      } else if (_manualPeers.remove(fp) != null) {
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  Future<void> _probeDisconnectedSessionPeers() async {
    if (_sessionSeenFingerprints.isEmpty) return;
    var changed = false;
    for (final fp in _sessionSeenFingerprints.toList()) {
      if (_peers.containsKey(fp) || _manualPeers.containsKey(fp)) continue;
      final cached = _peerEndpointCache[fp];
      if (cached == null) continue;
      final validAddresses = cached.addresses
          .where((a) => a.trim().isNotEmpty && a.trim() != '127.0.0.1')
          .toList();
      if (validAddresses.isEmpty && cached.endpoints.isEmpty) continue;
      final effectivePort = cached.port > 0 ? cached.port : 61734;
      final isTrusted = _trustedPeers.any((t) => _normalizeFp(t.fingerprint) == fp);
      final candidate = rust_api.DiscoveredPeerCard(
        instanceName: cached.deviceName,
        deviceName: cached.deviceName,
        fingerprint: fp,
        addresses: validAddresses,
        port: effectivePort,
        pairingOpen: false,
        isTrusted: isTrusted,
        deviceType: cached.deviceType,
        endpoints: cached.endpoints.isNotEmpty
            ? cached.endpoints
            : validAddresses.map((a) => '$a:$effectivePort').toList(),
      );
      final resolved = await _probeAndResolvePeerCard(candidate);
      if (_peers.containsKey(fp)) continue;
      if (resolved != null) {
        _manualPeers[fp] = resolved;
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  Future<void> _savePeerEndpoints() async {
    try {
      if (_configDir != null) {
        final data = _peerEndpointCache.map((k, v) => MapEntry(k, v.toJson()));
        await _safeAtomicWriteString(_peerEndpointsFile, jsonEncode(data));
      }
    } catch (e) {
      debugPrint('[BesideState] Error saving peer endpoints: $e');
    }
  }

  @visibleForTesting
  Future<void> savePeerEndpointsForTesting() => _savePeerEndpoints();

  void _recordPeerPresence({
    required String fingerprint,
    required String deviceName,
    String? address,
    int? port,
    bool isTrusted = false,
    String deviceType = 'unknown',
  }) {
    final fp = _normalizeFp(fingerprint);
    if (_isPlaceholderFingerprint(fp)) return;
    if (fp == _normalizeFp(_deviceInfo?.fingerprint ?? '')) return;
    _sessionSeenFingerprints.remove(fp);
    _sessionSeenFingerprints.add(fp);
    while (_sessionSeenFingerprints.length >
        BesideConstants.maxSessionSeenFingerprints) {
      _sessionSeenFingerprints.remove(_sessionSeenFingerprints.first);
    }

    final trusted = isTrusted || _trustedPeers.any((p) => _normalizeFp(p.fingerprint) == fp);
    final existingCached = _peerEndpointCache[fp];

    final resolvedPort = (port != null && port > 0)
        ? port
        : (existingCached != null && existingCached.port > 0 ? existingCached.port : 61734);

    final resolvedAddresses = <String>[];
    final cleanAddr = address?.trim() ?? '';
    if (cleanAddr.isNotEmpty && cleanAddr != '127.0.0.1') {
      resolvedAddresses.add(cleanAddr);
    } else if (existingCached != null) {
      resolvedAddresses.addAll(
        existingCached.addresses
            .where((a) => a.trim().isNotEmpty && a.trim() != '127.0.0.1'),
      );
    }

    final resolvedEndpoints = <String>[];
    for (final addr in resolvedAddresses) {
      resolvedEndpoints.add('$addr:$resolvedPort');
    }

    final trimmedName = deviceName.trim();
    final existingName = _peers[fp]?.deviceName ??
        _manualPeers[fp]?.deviceName ??
        existingCached?.deviceName ??
        _trustedPeers
            .where((p) => _normalizeFp(p.fingerprint) == fp)
            .map((p) => p.deviceName)
            .firstOrNull;
    final resolvedName = (trimmedName.isNotEmpty && trimmedName != 'Closr Device')
        ? trimmedName
        : ((existingName != null &&
                existingName.isNotEmpty &&
                existingName != 'Closr Device')
            ? existingName
            : (trimmedName.isNotEmpty ? trimmedName : 'Closr Device'));

    final resolvedType = (deviceType != 'unknown' && deviceType.isNotEmpty)
        ? deviceType
        : (existingCached?.deviceType ?? 'unknown');

    if (resolvedAddresses.isNotEmpty) {
      _peerEndpointCache[fp] = PeerEndpointCacheEntry(
        fingerprint: fp,
        deviceName: resolvedName,
        addresses: resolvedAddresses,
        port: resolvedPort,
        endpoints: resolvedEndpoints,
        deviceType: resolvedType,
        lastSeen: DateTime.now(),
      );
      _prunePeerEndpointCache();
      unawaited(_savePeerEndpoints());
    }

    final existingInstanceName = _peers[fp]?.instanceName ?? _manualPeers[fp]?.instanceName;
    final resolvedInstanceName = (existingInstanceName != null && existingInstanceName.isNotEmpty)
        ? existingInstanceName
        : resolvedName;

    if (_peers.containsKey(fp)) {
      final existing = _peers[fp]!;
      _unconfirmedPeerFingerprints.remove(fp);
      final mergedAddresses = {...existing.addresses, ...resolvedAddresses}.toList();
      final mergedEndpoints = {...existing.endpoints, ...resolvedEndpoints}.toList();
      _peers[fp] = rust_api.DiscoveredPeerCard(
        instanceName: existing.instanceName,
        deviceName: resolvedName,
        fingerprint: fp,
        addresses: mergedAddresses,
        port: existing.port > 0 ? existing.port : resolvedPort,
        pairingOpen: existing.pairingOpen,
        isTrusted: trusted,
        deviceType: existing.deviceType != 'unknown' ? existing.deviceType : resolvedType,
        endpoints: mergedEndpoints,
      );
      _manualPeers.remove(fp);
      notifyListeners();
    } else if (resolvedAddresses.isNotEmpty) {
      _manualPeers[fp] = rust_api.DiscoveredPeerCard(
        instanceName: resolvedInstanceName,
        deviceName: resolvedName,
        fingerprint: fp,
        addresses: resolvedAddresses,
        port: resolvedPort,
        pairingOpen: false,
        isTrusted: trusted,
        deviceType: resolvedType,
        endpoints: resolvedEndpoints,
      );
      notifyListeners();
    }
  }

  @visibleForTesting
  void recordPeerPresenceForTesting({
    required String fingerprint,
    required String deviceName,
    String? address,
    int? port,
    bool isTrusted = false,
    String deviceType = 'unknown',
  }) {
    _recordPeerPresence(
      fingerprint: fingerprint,
      deviceName: deviceName,
      address: address,
      port: port,
      isTrusted: isTrusted,
      deviceType: deviceType,
    );
  }

  Future<void> addHistoryItem(BesideHistoryItem item, {bool save = true}) async {
    _history.insert(0, item);
    if (_history.length > BesideConstants.maxHistoryItems) {
      _history.removeRange(BesideConstants.maxHistoryItems, _history.length);
    }
    _successfulTransfersCount++;
    notifyListeners();
    if (save) {
      await _saveHistory();
      await _saveSettings();
    }
  }

  Future<void> deleteHistoryItem(String id, {bool deleteFileFromDisk = false}) async {
    final itemIndex = _history.indexWhere((item) => item.id == id);
    if (itemIndex == -1) return;
    final item = _history[itemIndex];

    if (deleteFileFromDisk && !item.isOutgoing && item.filePath != null && item.filePath!.trim().isNotEmpty) {
      await _deleteDiskFileOrFolder(item.filePath!, isFolder: item.isFolder);
    }

    _history.remove(item);
    notifyListeners();
    await _saveHistory();
  }

  Future<void> clearHistory({HistoryType? type, bool deleteFilesFromDisk = false}) async {
    final snapshot = _history.where((item) => type == null || item.type == type).toSet();
    if (deleteFilesFromDisk) {
      for (final item in snapshot) {
        if (!item.isOutgoing && item.filePath != null && item.filePath!.trim().isNotEmpty) {
          await _deleteDiskFileOrFolder(item.filePath!, isFolder: item.isFolder);
        }
      }
    }
    _history.removeWhere(snapshot.contains);
    notifyListeners();
    await _saveHistory();
  }

  Future<void> _deleteDiskFileOrFolder(String path, {bool isFolder = false}) async {
    try {
      final file = File(path);
      if (file.existsSync()) {
        await file.delete();
        return;
      }
      final dir = Directory(path);
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
        return;
      }
    } catch (e) {
      debugPrint('[BesideState] Could not delete file/folder at $path from disk: $e');
    }
  }

  Future<int> _cleanOrphanPartFiles() async {
    if (_saveDirectory == null) return 0;
    int cleaned = 0;
    try {
      final dir = Directory(_saveDirectory!);
      if (!dir.existsSync()) return 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && RegExp(r'^\.closr-[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}\.part$').hasMatch(entity.uri.pathSegments.last)) {
          try {
            final modified = await entity.lastModified();
            if (DateTime.now().difference(modified) < const Duration(days: 2)) continue;
            await entity.delete();
            cleaned++;
          } catch (e) {
            debugPrint('[BesideState] Could not delete orphan .part file ${entity.path}: $e');
          }
        }
      }
      if (cleaned > 0) {
        debugPrint('[BesideState] Cleaned up $cleaned orphan .part file(s) from $_saveDirectory');
      }
    } catch (e) {
      debugPrint('[BesideState] Error during orphan .part cleanup: $e');
    }
    return cleaned;
  }

  @visibleForTesting
  Future<int> cleanOrphanPartFiles() => _cleanOrphanPartFiles();

  @visibleForTesting
  void addHistoryItemForTesting(BesideHistoryItem item) {
    _history.insert(0, item);
    notifyListeners();
  }

  Future<void> initialize() async {
    _initError = null;
    try {
      if (Platform.isWindows) {
        final customConfig = Platform.environment['CLOSR_CONFIG_DIR'] ??
            Platform.environment['BESIDE_CONFIG_DIR'];
        if (customConfig != null && customConfig.trim().isNotEmpty) {
          _configDir = customConfig.trim();
        } else if (isStoreDistribution) {
          final packagedDir = await PlatformService.getPackagedLocalDataDir();
          if (packagedDir != null && packagedDir.isNotEmpty) {
            _configDir = packagedDir;
          } else {
            try {
              final supportDir = await getApplicationSupportDirectory();
              _configDir = supportDir.path;
            } catch (_) {
              final localAppData = Platform.environment['LOCALAPPDATA'] ??
                  Platform.environment['APPDATA'] ??
                  '.';
              _configDir = '$localAppData\\ClosrStore';
            }
          }
        } else {
          final userProfile = Platform.environment['USERPROFILE'] ??
              Platform.environment['APPDATA'] ??
              '.';
          _configDir = resolveAndMigrateConfigDir(
            '$userProfile\\Documents\\beside_config',
            '$userProfile\\Documents\\closr_config',
          );
        }
      } else {
        try {
          final appDir = await getApplicationDocumentsDirectory();
          _configDir = resolveAndMigrateConfigDir(
            '${appDir.path}/beside_config',
            '${appDir.path}/closr_config',
          );
        } catch (e) {
          debugPrint('getApplicationDocumentsDirectory error: $e');
          _configDir = resolveAndMigrateConfigDir(
            './beside_config',
            './closr_config',
          );
        }
      }

      // Ensure directory exists
      final cfgDir = Directory(_configDir!);
      if (!cfgDir.existsSync()) {
        cfgDir.createSync(recursive: true);
      }

      // Default save directory: query Android SAF default or fallback to app directory
      final safDefault = await PlatformService.getDefaultSaveDirectory();
      if (safDefault != null && safDefault.isNotEmpty) {
        _saveDirectory = safDefault;
      } else if (Platform.isWindows) {
        final userProfile = Platform.environment['USERPROFILE'] ?? '.';
        _saveDirectory = '$userProfile\\Downloads\\Closr';
      } else {
        _saveDirectory = '${_configDir!}/../beside_downloads';
      }

      final saveDir = Directory(_saveDirectory!);
      if (!saveDir.existsSync()) {
        try {
          saveDir.createSync(recursive: true);
        } catch (_) {}
      }

      await _loadSettings();
      await _loadHistory();
      await _loadChatHistory();
      await _loadPeerEndpoints();
      unawaited(_cleanOrphanPartFiles());

      // Load or generate identity with custom or platform-detected device name
      _deviceInfo = await rust_api.initDeviceIdentity(
        configDir: _configDir!,
        deviceName: _customDeviceName,
        deviceType: _deviceType,
      );
      if (isStoreDistribution) {
        StoreLicenseService.setLicenseChangedListener(() {
          unawaited(syncStoreProStatus(isBackground: true));
        });
        await syncStoreProStatus(isBackground: false);
        _startLicenseSyncTimer();
      } else {
        await refreshLicenseStatus();
        final nowSecs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (isPro) {
          if (_lastValidatedAt == 0 || (nowSecs - _lastValidatedAt) > 86400) {
            unawaited(validateProLicense(isBackground: true));
          }
          _startLicenseSyncTimer();
        } else {
          if (!_proDeactivatedOnPurpose) {
            final savedKey = getSavedPersistentLicenseKey();
            if (savedKey != null && savedKey.isNotEmpty) {
              unawaited(
                activateProLicense(savedKey).catchError((err) {
                  debugPrint('[BesideState] Auto-restore pro license failed: $err');
                  return _licenseInfo ?? const rust_api.AppLicenseInfo(isPro: false);
                }),
              );
            }
          }
        }
      }
      notifyListeners();

      await refreshTrustedPeers();
      await loadDeviceGroups();
      if (!_isReceivingPaused) {
        await startListener();
      }
      await startDiscovery();

      _initialized = true;
      _startNetworkMonitor();
      _startDiscoveryHealthTimer();
      _syncWindowsTrayState();
      notifyListeners();
      if (!isStoreDistribution) {
        unawaited(maybeRunAutomaticUpdateCheck());
      }
    } catch (e, stack) {
      debugPrint('Error initializing BesideState: $e\n$stack');
      _initError = e.toString();
      notifyListeners();
    }
  }

  Future<void> retryInitialize() async {
    _initError = null;
    _initialized = false;
    notifyListeners();
    await initialize();
  }

  /// Deletes only the identity certificate and key files without touching
  /// chat messages, history, or settings. Then re-initializes.
  Future<void> resetIdentityAndReinitialize() async {
    if (_configDir != null) {
      final identityFiles = [
        'device_cert.der',
        'device_key.enc',
        'device_key.der',
        'device.cert',
        'device.key',
        '.keystore_dek',
      ];
      for (final name in identityFiles) {
        try {
          final f = File('$_configDir/$name');
          if (f.existsSync()) {
            await f.delete();
          }
        } catch (e) {
          debugPrint('[BesideState] Error deleting identity file $name: $e');
        }
      }
    }
    _deviceInfo = null;
    _initialized = false;
    _initError = null;
    notifyListeners();
    await initialize();
  }

  Future<void> _enforceFreeDefaultsIfNeeded() async {
    if (isPro) return;
    if (_autoAcceptTrusted) {
      _autoAcceptTrusted = false;
      try {
        await rust_api.setAutoAcceptTrusted(enabled: false);
      } catch (_) {}
    }
    if (_backgroundVisibility) {
      _backgroundVisibility = false;
    }
    if (_themeMode != ThemeMode.dark) {
      _themeMode = ThemeMode.dark;
      themeModeNotifier.value = ThemeMode.dark;
      BesideColors.isDark = true;
      await PlatformService.setWindowTheme(true);
    }
  }

  Future<void> _applyStoreLicenseResult(StoreLicenseResult result) async {
    _storeEntitlementState = result.state;
    if (result.state == StoreEntitlementState.owned) {
      _storeLicenseErrorMessage = null;
      _licenseInfo = const rust_api.AppLicenseInfo(
        isPro: true,
        licenseId: 'ms-store-pro',
      );
      try {
        await rust_api.setStoreProUnlocked(unlocked: true);
      } catch (e) {
        debugPrint('[BesideState] setStoreProUnlocked(true) warning: $e');
      }
      _startLicenseSyncTimer();
      _syncWindowsTrayState();
      notifyListeners();
      return;
    }

    if (result.state == StoreEntitlementState.notOwned) {
      _storeLicenseErrorMessage = null;
      _licenseInfo = const rust_api.AppLicenseInfo(isPro: false);
      try {
        await rust_api.setStoreProUnlocked(unlocked: false);
      } catch (e) {
        debugPrint('[BesideState] setStoreProUnlocked(false) warning: $e');
      }
      await _enforceFreeDefaultsIfNeeded();
      _syncWindowsTrayState();
      notifyListeners();
      return;
    }

    // Transient failures (`offline`, `error`) or user `cancelled`: preserve any
    // previously active Store entitlement rather than dropping Pro mid-session.
    _storeLicenseErrorMessage =
        result.errorMessage.isNotEmpty ? result.errorMessage : null;
    notifyListeners();
  }

  /// Queries Microsoft Store add-on ownership via `com.beside.app/store` and
  /// pushes confirmed changes into the Rust core flag.
  Future<StoreLicenseResult> syncStoreProStatus({
    bool isBackground = true,
    bool isRefresh = false,
  }) async {
    if (!isBackground) {
      _storeEntitlementState = StoreEntitlementState.checking;
      _storeLicenseErrorMessage = null;
      notifyListeners();
    }
    final result = isRefresh
        ? await StoreLicenseService.refreshProStatus()
        : await StoreLicenseService.getProStatus();
    await _applyStoreLicenseResult(result);
    return result;
  }

  /// Launches the Microsoft Store in-app purchase flow for Beside Pro (Windows).
  Future<StoreLicenseResult> purchaseStorePro() async {
    _storePurchaseInProgress = true;
    _storeLicenseErrorMessage = null;
    notifyListeners();
    try {
      final result = await StoreLicenseService.purchasePro();
      _storePurchaseInProgress = false;
      await _applyStoreLicenseResult(result);
      return result;
    } catch (e) {
      _storePurchaseInProgress = false;
      final fallback = StoreLicenseResult(
        state: StoreEntitlementState.error,
        isOwned: false,
        errorMessage: e.toString(),
      );
      await _applyStoreLicenseResult(fallback);
      return fallback;
    }
  }

  /// Explicitly refreshes Store entitlement ownership from Microsoft Store.
  Future<StoreLicenseResult> restoreStoreProPurchase() async {
    return syncStoreProStatus(isBackground: false, isRefresh: true);
  }

  Future<void> refreshLicenseStatus() async {
    if (isStoreDistribution) {
      await syncStoreProStatus(isBackground: true);
      return;
    }
    if (_configDir == null) return;
    try {
      _licenseInfo = await rust_api.getLicenseStatus(configDir: _configDir!);
      await _enforceFreeDefaultsIfNeeded();
      _syncWindowsTrayState();
      notifyListeners();
    } catch (e) {
      debugPrint('[BesideState] Error loading license status: $e');
    }
  }

  Future<rust_api.AppLicenseInfo> activateProLicense(
    String keyOrCert, {
    String? customServerUrl,
  }) async {
    if (isStoreDistribution) {
      throw UnsupportedError(
        'License key activation is disabled in the Microsoft Store build.',
      );
    }
    if (_configDir == null) {
      throw Exception('Closr is still initializing. Please try again.');
    }
    final trimmed = keyOrCert.trim();
    if (trimmed.isEmpty) {
      throw Exception('Please enter a license key or offline license certificate.');
    }

    String certJson;
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      certJson = trimmed;
    } else {
      final server = (customServerUrl != null && customServerUrl.trim().isNotEmpty)
          ? customServerUrl.trim().replaceAll(RegExp(r'/+$'), '')
          : _licenseServerUrl;
      final uri = Uri.parse('$server/api/v1/activate');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({
          'license_key': trimmed,
          'device_fingerprint': _deviceInfo?.fingerprint ?? '',
          'device_name':
              _customDeviceName ?? _deviceInfo?.deviceName ?? 'Closr Device',
          'device_type': _deviceType,
        }));
        final resp = await req.close().timeout(const Duration(seconds: 12));
        final body = await resp.transform(utf8.decoder).join();
        Map<String, dynamic>? decoded;
        try {
          decoded = jsonDecode(body) as Map<String, dynamic>;
        } catch (_) {}

        if (resp.statusCode != 200 || decoded == null) {
          final errMsg = decoded?['error']?.toString() ??
              'Activation server returned HTTP ${resp.statusCode}.';
          throw Exception(errMsg);
        }
        final certField = decoded['certificate'];
        if (certField is String) {
          certJson = certField;
        } else if (certField is Map) {
          certJson = jsonEncode(certField);
        } else {
          throw Exception('Activation response missing signed certificate.');
        }
      } finally {
        client.close();
      }
    }

    final info = await rust_api.activateOfflineProLicense(
      configDir: _configDir!,
      certJson: certJson,
    );
    _licenseInfo = info;
    _proDeactivatedOnPurpose = false;
    _lastValidatedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _savePersistentLicenseKey(trimmed);
    await _saveSettings();
    _startLicenseSyncTimer();
    notifyListeners();
    return info;
  }

  /// Retrieves any saved license key string from persistent public storage
  /// (`.beside_pro_key`), surviving app uninstalls and clean reinstalls.
  String? getSavedPersistentLicenseKey() {
    if (isStoreDistribution) return null;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_pro_key');
        if (f.existsSync()) {
          final val = f.readAsStringSync().trim();
          if (val.isNotEmpty) return val;
        }
      }
    } catch (_) {}
    try {
      if (_configDir != null) {
        final f = File('$_configDir/.beside_pro_key');
        if (f.existsSync()) {
          final val = f.readAsStringSync().trim();
          if (val.isNotEmpty) return val;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _savePersistentLicenseKey(String key) async {
    if (isStoreDistribution) return;
    final trimmed = key.trim();
    if (trimmed.isEmpty) return;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_pro_key');
        await f.writeAsString(trimmed);
      }
    } catch (e) {
      debugPrint('[BesideState] Could not save persistent license to saveDir: $e');
    }
    try {
      if (_configDir != null) {
        final f = File('$_configDir/.beside_pro_key');
        await f.writeAsString(trimmed);
      }
    } catch (e) {
      debugPrint('[BesideState] Could not save persistent license to configDir: $e');
    }
  }

  Future<void> _clearPersistentLicenseKey() async {
    if (isStoreDistribution) return;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_pro_key');
        if (f.existsSync()) {
          await f.delete();
        }
      }
    } catch (_) {}
    try {
      if (_configDir != null) {
        final f = File('$_configDir/.beside_pro_key');
        if (f.existsSync()) {
          await f.delete();
        }
      }
    } catch (_) {}
  }

  String? _getSavedPersistentDeviceName() {
    if (isStoreDistribution) return null;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_device_name');
        if (f.existsSync()) {
          final val = f.readAsStringSync().trim();
          if (val.isNotEmpty) return val;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _savePersistentDeviceName(String name) async {
    if (isStoreDistribution) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_device_name');
        await f.writeAsString(trimmed);
      }
    } catch (_) {}
  }

  Future<void> _clearPersistentDeviceName() async {
    if (isStoreDistribution) return;
    try {
      if (_saveDirectory != null) {
        final f = File('$_saveDirectory/.beside_device_name');
        if (f.existsSync()) {
          await f.delete();
        }
      }
    } catch (_) {}
    try {
      if (_configDir != null) {
        final f = File('$_configDir/.beside_device_name');
        if (f.existsSync()) {
          await f.delete();
        }
      }
    } catch (_) {}
  }

  Future<void> deactivateProLicense() async {
    if (isStoreDistribution) return;
    if (_configDir == null) return;

    // 1. Notify server to free the slot for this device
    final key = getSavedPersistentLicenseKey() ?? _licenseInfo?.licenseId;
    final fp = _deviceInfo?.fingerprint;
    final name = _customDeviceName ?? _deviceInfo?.deviceName;

    if (key != null && key.isNotEmpty && !key.startsWith('{')) {
      try {
        final uri = Uri.parse('$_licenseServerUrl/api/v1/deactivate');
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({
          'license_key': key,
          if (fp != null && fp.isNotEmpty) 'device_fingerprint': fp,
          if (name != null && name.isNotEmpty) 'device_name': name,
        }));
        await req.close().timeout(const Duration(seconds: 5));
        client.close();
      } catch (e) {
        debugPrint('[BesideState] Error notifying license server during deactivation: $e');
      }
    }

    // 2. Clear persistent license files and device name
    await _clearPersistentLicenseKey();
    await _clearPersistentDeviceName();
    _proDeactivatedOnPurpose = true;
    _licenseSyncTimer?.cancel();
    _licenseSyncTimer = null;
    await _saveSettings();

    // 3. Deactivate locally in Rust and refresh state
    try {
      await rust_api.deactivateProLicense(configDir: _configDir!);
    } catch (e) {
      debugPrint('[BesideState] Error deactivating local pro license in rust: $e');
    }
    await refreshLicenseStatus();
  }

  void _startLicenseSyncTimer() {
    _licenseSyncTimer?.cancel();
    if (!isPro) return;
    _licenseSyncTimer = Timer.periodic(const Duration(hours: 24), (_) {
      if (isStoreDistribution) {
        unawaited(syncStoreProStatus(isBackground: true));
      } else {
        validateProLicense(isBackground: true);
      }
    });
  }

  /// Checks active Pro license with Cloudflare license server on demand.
  /// Refreshes local certificate if valid, or reverts to Free if revoked/deactivated.
  Future<LicenseSyncResult> checkLicenseWithServer() async {
    if (isStoreDistribution) {
      final result = await syncStoreProStatus(isBackground: false);
      if (result.isOwned) return LicenseSyncResult.valid;
      if (result.isTransientFailure) return LicenseSyncResult.networkError;
      return LicenseSyncResult.deactivated;
    }
    if (_configDir == null || !isPro) return LicenseSyncResult.deactivated;

    final key = getSavedPersistentLicenseKey() ?? _licenseInfo?.licenseId;
    if (key == null || key.isEmpty || key.startsWith('{')) {
      return LicenseSyncResult.offlineCertOnly;
    }

    final fp = _deviceInfo?.fingerprint ?? '';
    final nowSecs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    try {
      final uri = Uri.parse('$_licenseServerUrl/api/v1/validate');
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'license_key': key,
        'device_fingerprint': fp,
      }));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body = await resp.transform(utf8.decoder).join();
      client.close();

      Map<String, dynamic>? decoded;
      try {
        decoded = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {}

      if (resp.statusCode == 200 && decoded != null) {
        final certField = decoded['certificate'];
        String? certJson;
        if (certField is String) {
          certJson = certField;
        } else if (certField is Map) {
          certJson = jsonEncode(certField);
        }

        if (certJson != null && certJson.isNotEmpty) {
          final info = await rust_api.activateOfflineProLicense(
            configDir: _configDir!,
            certJson: certJson,
          );
          _licenseInfo = info;
          _lastValidatedAt = nowSecs;
          await _saveSettings();
          notifyListeners();
          return LicenseSyncResult.valid;
        }
      } else if (resp.statusCode == 403 || resp.statusCode == 404) {
        // 403: license revoked or refunded
        // 404: device slot deactivated via portal, uninstaller, or reclaimed
        debugPrint('[BesideState] License validation returned ${resp.statusCode}: dropping to Free.');
        try {
          await rust_api.deactivateProLicense(configDir: _configDir!);
        } catch (_) {}
        await _clearPersistentLicenseKey();
        await _clearPersistentDeviceName();
        _proDeactivatedOnPurpose = true;
        _licenseSyncTimer?.cancel();
        _licenseSyncTimer = null;
        await _saveSettings();
        await refreshLicenseStatus();
        return LicenseSyncResult.deactivated;
      }
    } catch (e) {
      debugPrint('[BesideState] License validation connection check error: $e');
      return LicenseSyncResult.networkError;
    }

    return LicenseSyncResult.networkError;
  }

  /// Periodic background sync and offline grace validation against Cloudflare license server
  Future<bool> validateProLicense({bool isBackground = true}) async {
    if (isStoreDistribution) {
      final result = await syncStoreProStatus(isBackground: isBackground);
      return result.isOwned || isPro;
    }
    final result = await checkLicenseWithServer();
    if (result == LicenseSyncResult.deactivated) {
      return false;
    }

    // Offline Grace Check: If cert has expired and no validation for 14 days, drop to Free
    final nowSecs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    rust_api.AppLicenseInfo? status;
    try {
      status = await rust_api.getLicenseStatus(configDir: _configDir!);
    } catch (_) {}
    if (status != null && !status.isPro && _lastValidatedAt > 0) {
      final offlineSeconds = nowSecs - _lastValidatedAt;
      if (offlineSeconds > (14 * 86400)) {
        debugPrint('[BesideState] Offline grace expired (>$offlineSeconds s). Reverting to Free.');
        try {
          await rust_api.deactivateProLicense(configDir: _configDir!);
        } catch (_) {}
        await refreshLicenseStatus();
        return false;
      }
    }

    return true;
  }

  Future<void> _loadSettings() async {
    try {
      // Determine sensible defaults by host platform
      String defaultType = 'laptop';
      String defaultName = 'Closr Device';

      if (!kIsWeb) {
        if (Platform.isWindows) {
          defaultType = 'laptop';
          final comp = Platform.environment['COMPUTERNAME'];
          defaultName = (comp != null && comp.isNotEmpty) ? comp : 'Windows PC';
        } else if (Platform.isAndroid) {
          defaultType = 'phone';
          defaultName = 'Android Phone';
        } else if (Platform.isMacOS) {
          defaultType = 'laptop';
          defaultName = 'MacBook';
        } else if (Platform.isIOS) {
          defaultType = 'phone';
          defaultName = 'iPhone';
        } else if (Platform.isLinux) {
          defaultType = 'desktop';
          defaultName = 'Linux PC';
        }
      }

      _deviceType = defaultType;
      _customDeviceName = defaultName;

      if (_settingsFile.existsSync()) {
        Map<String, dynamic>? json;
        try {
          final content = await _settingsFile.readAsString();
          final dynamic decoded = jsonDecode(content);
          if (decoded is Map<String, dynamic>) {
            json = decoded;
          } else {
            throw const FormatException('Settings JSON root is not an object');
          }
        } catch (e) {
          debugPrint('[BesideState] Corrupted settings.json detected: $e');
          await _backupAndResetCorruptFile(_settingsFile, '{}');
        }

        if (json != null) {
          if (json.containsKey('saveDirectory')) {
            final savedDir = json['saveDirectory'] as String?;
            if (savedDir != null && savedDir.trim().isNotEmpty) {
              final trimmedDir = savedDir.trim();
              final dir = Directory(trimmedDir);
              bool isValid = true;
              try {
                final cleanPath = dir.path.replaceAll(r'\', '/');
                if (cleanPath == '/' || cleanPath == 'C:/' || cleanPath.toLowerCase() == 'c:/windows') {
                  isValid = false;
                } else if (!dir.existsSync()) {
                  dir.createSync(recursive: true);
                }
                if (isValid) {
                  // Verify that the directory is writable
                  final testFile = File('${dir.path}/.beside_write_test_${DateTime.now().millisecondsSinceEpoch}');
                  testFile.writeAsStringSync('ok');
                  testFile.deleteSync();
                }
              } catch (_) {
                isValid = false;
              }
              if (isValid) {
                _saveDirectory = trimmedDir;
              }
            }
          }
          if (json.containsKey('autoAcceptTrusted')) {
            _autoAcceptTrusted = json['autoAcceptTrusted'] as bool? ?? false;
          }
          if (json.containsKey('hasCompletedSetup')) {
            _hasCompletedSetup = json['hasCompletedSetup'] as bool? ?? false;
          } else if (json.containsKey('deviceName') || json.containsKey('deviceType')) {
            // Existing install upgrade: already had device configured
            _hasCompletedSetup = true;
          }
          if (json.containsKey('deviceType')) {
            _deviceType = json['deviceType'] as String? ?? defaultType;
          }
          if (json.containsKey('deviceName')) {
            final savedName = json['deviceName'] as String?;
            if (savedName != null) {
              final sanitized = savedName
                  .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
                  .trim();
              if (sanitized.isNotEmpty && sanitized != 'Closr Mobile') {
                _customDeviceName = sanitized.length > BesideConstants.maxDeviceNameLength
                    ? sanitized.substring(0, BesideConstants.maxDeviceNameLength)
                    : sanitized;
              } else if (savedName == 'Closr Mobile' && !kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
                _customDeviceName = defaultName;
              }
            }
          }
          if (json.containsKey('themeMode')) {
            final modeStr = json['themeMode'] as String?;
            if (modeStr == 'light') {
              _themeMode = ThemeMode.light;
            } else if (modeStr == 'system') {
              _themeMode = ThemeMode.system;
            } else {
              _themeMode = ThemeMode.dark;
            }
            themeModeNotifier.value = _themeMode;
          }
          if (json.containsKey('licenseServerUrl')) {
            final srv = json['licenseServerUrl'] as String?;
            if (srv != null && srv.trim().isNotEmpty) {
              final trimmed = srv.trim().replaceAll(RegExp(r'/+$/'), '');
              final uri = Uri.tryParse(trimmed);
              if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
                _licenseServerUrl = trimmed;
              }
            }
          }
          if (json.containsKey('proDeactivatedOnPurpose')) {
            _proDeactivatedOnPurpose = json['proDeactivatedOnPurpose'] as bool? ?? false;
          }
          if (json.containsKey('lastValidatedAt')) {
            _lastValidatedAt = json['lastValidatedAt'] as int? ?? 0;
          }
        if (json.containsKey('startupConsentAsked')) {
          _startupConsentAsked = json['startupConsentAsked'] as bool? ?? false;
        }
        if (json.containsKey('trayHintShown')) {
          _trayHintShown = json['trayHintShown'] as bool? ?? false;
        }
        if (json.containsKey('receivingPaused')) {
          _isReceivingPaused = json['receivingPaused'] as bool? ?? false;
        }
        if (json.containsKey('autoCopyReceivedText')) {
          _autoCopyReceivedText = json['autoCopyReceivedText'] as bool? ?? false;
        }
        if (json.containsKey('hideMessagePreviews')) {
          _hideMessagePreviews = json['hideMessagePreviews'] as bool? ?? true;
        }
        if (json.containsKey('explorerContextMenu')) {
          _explorerContextMenu = json['explorerContextMenu'] as bool? ?? true;
        }
        if (json.containsKey('backgroundVisibility')) {
          _backgroundVisibility = json['backgroundVisibility'] as bool? ?? false;
        }
        if (json['checkUpdatesAutomatically'] is bool) {
          _checkUpdatesAutomatically = json['checkUpdatesAutomatically'] as bool;
        }
        if (json['includePreReleases'] is bool) {
          _includePreReleases = json['includePreReleases'] as bool;
        }
        if (json['lastUpdateCheckAt'] is String) {
          _lastUpdateCheckAt = DateTime.tryParse(
            json['lastUpdateCheckAt'] as String,
          );
        }
        if (json['updateRateLimitResetAt'] is String) {
          _updateRateLimitResetAt = DateTime.tryParse(
            json['updateRateLimitResetAt'] as String,
          );
        }
        if (json['updateEtag'] is String) {
          _updateEtag = json['updateEtag'] as String;
        }
        if (json['skippedUpdateVersion'] is String) {
          final skipped = (json['skippedUpdateVersion'] as String).trim();
          _skippedUpdateVersion = skipped.isNotEmpty ? skipped : null;
        }
        if (json['cachedLatestRelease'] is Map) {
          _latestReleaseInfo = ReleaseInfo.fromJson(
            Map<String, dynamic>.from(json['cachedLatestRelease'] as Map),
          );
        }
        if (json['successfulTransfersCount'] is int) {
          _successfulTransfersCount = json['successfulTransfersCount'] as int;
        }
        if (json['feedbackDismissed'] is bool) {
          _feedbackDismissed = json['feedbackDismissed'] as bool;
        }
        if (json['feedbackSubmitted'] is bool) {
          _feedbackSubmitted = json['feedbackSubmitted'] as bool;
        }
        if (json['blockedPeers'] is List) {
          _blockedPeers.clear();
          for (final item in json['blockedPeers'] as List) {
            if (item is Map<String, dynamic>) {
              final entry = BlockedPeerEntry.fromJson(item);
              if (entry.fingerprint.isNotEmpty &&
                  !_isPlaceholderFingerprint(entry.fingerprint)) {
                _blockedPeers[entry.fingerprint] = entry;
              }
            } else if (item is String && item.trim().isNotEmpty) {
              final norm = _normalizeFp(item);
              if (!_isPlaceholderFingerprint(norm)) {
                _blockedPeers[norm] = BlockedPeerEntry(
                  fingerprint: norm,
                  deviceName: 'Blocked Device',
                );
              }
            }
          }
        }
        BesideColors.isDark = isDarkMode;
        await PlatformService.setWindowTheme(BesideColors.isDark);
        }
      } else {
        // Clean install or app data wiped: restore persistent device name if found in Beside folder
        final persistedName = _getSavedPersistentDeviceName();
        if (persistedName != null && persistedName.isNotEmpty) {
          _customDeviceName = persistedName;
        }
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        _startWithWindows = await PlatformService.getStartWithWindows();
        if (_startWithWindows && !_startupConsentAsked) {
          _startupConsentAsked = true;
          await _saveSettings();
        }
        if (!isStoreDistribution) {
          await PlatformService.setExplorerContextMenu(_explorerContextMenu);
        }
      }
      try {
        await rust_api.setAutoAcceptTrusted(enabled: _autoAcceptTrusted);
      } catch (_) {}
    } catch (e) {
      debugPrint('Error loading settings: $e');
    }
  }

  Future<void> _saveSettings() async {
    if (_configDir == null) return;
    try {
      final data = {
        'saveDirectory': _saveDirectory,
        'autoAcceptTrusted': _autoAcceptTrusted,
        'deviceType': _deviceType,
        'deviceName': _customDeviceName,
        'hasCompletedSetup': _hasCompletedSetup,
        'themeMode': _themeMode.name,
        'licenseServerUrl': _licenseServerUrl,
        'proDeactivatedOnPurpose': _proDeactivatedOnPurpose,
        'lastValidatedAt': _lastValidatedAt,
        'startupConsentAsked': _startupConsentAsked,
        'trayHintShown': _trayHintShown,
        'explorerContextMenu': _explorerContextMenu,
        'receivingPaused': _isReceivingPaused,
        'autoCopyReceivedText': _autoCopyReceivedText,
        'hideMessagePreviews': _hideMessagePreviews,
        'backgroundVisibility': _backgroundVisibility,
        'checkUpdatesAutomatically': _checkUpdatesAutomatically,
        'includePreReleases': _includePreReleases,
        'lastUpdateCheckAt': _lastUpdateCheckAt?.toIso8601String(),
        'updateRateLimitResetAt': _updateRateLimitResetAt?.toIso8601String(),
        'updateEtag': _updateEtag,
        'skippedUpdateVersion': _skippedUpdateVersion,
        'cachedLatestRelease': _latestReleaseInfo?.toJson(),
        'successfulTransfersCount': _successfulTransfersCount,
        'feedbackDismissed': _feedbackDismissed,
        'feedbackSubmitted': _feedbackSubmitted,
        'blockedPeers': _blockedPeers.values.map((e) => e.toJson()).toList(),
      };
      await _safeAtomicWriteString(_settingsFile, jsonEncode(data));
    } catch (e) {
      debugPrint('Error saving settings: $e');
    }
  }

  @visibleForTesting
  Future<void> saveSettingsForTesting() => _saveSettings();

  /// Registers a device the user connected to by IP. Its real identity is unknown until
  /// pairing completes (see [adoptPairedManualPeer]); until then it is keyed by endpoint.
  void injectManualPeer(rust_api.DiscoveredPeerCard peer) {
    _manualPeers[_peerKey(peer)] = peer;
    if (!_isPlaceholderFingerprint(peer.fingerprint)) {
      _peerEndpointCache[_normalizeFp(peer.fingerprint)] = PeerEndpointCacheEntry(
        fingerprint: _normalizeFp(peer.fingerprint),
        deviceName: peer.deviceName,
        addresses: peer.addresses,
        port: peer.port,
        endpoints: peer.endpoints,
        deviceType: peer.deviceType,
        lastSeen: DateTime.now(),
      );
      unawaited(_savePeerEndpoints());
    }
    notifyListeners();
  }

  /// After pairing with a manually connected device, replace its placeholder entry with its
  /// real identity (learned from the verified TLS handshake). From then on it merges with
  /// the same device if mDNS discovers it later, and it carries its true trust state.
  void adoptPairedManualPeer(
    rust_api.DiscoveredPeerCard manual, {
    required String fingerprint,
    String? deviceName,
    bool isTrusted = true,
  }) {
    final fp = _normalizeFp(fingerprint);
    if (fp.isEmpty) return;
    _manualPeers.remove(_peerKey(manual));
    final resolvedCard = rust_api.DiscoveredPeerCard(
      instanceName: manual.instanceName,
      deviceName: (deviceName != null && deviceName.trim().isNotEmpty)
          ? deviceName
          : manual.deviceName,
      fingerprint: fp,
      addresses: manual.addresses,
      port: manual.port,
      pairingOpen: false,
      isTrusted: isTrusted || _trustedPeers.any((p) => _normalizeFp(p.fingerprint) == fp),
      deviceType: manual.deviceType,
      endpoints: manual.endpoints,
    );
    _manualPeers[fp] = resolvedCard;
    _peerEndpointCache[fp] = PeerEndpointCacheEntry(
      fingerprint: fp,
      deviceName: resolvedCard.deviceName,
      addresses: resolvedCard.addresses,
      port: resolvedCard.port,
      endpoints: resolvedCard.endpoints,
      deviceType: resolvedCard.deviceType,
      lastSeen: DateTime.now(),
    );
    unawaited(_savePeerEndpoints());
    notifyListeners();
  }

  @visibleForTesting
  void clearDiscoveredPeersForTesting() {
    _peers.clear();
    _manualPeers.clear();
    _sessionSeenFingerprints.clear();
    notifyListeners();
  }

  @visibleForTesting
  void updateDiscoveredPeersForTesting(List<rust_api.DiscoveredPeerCard> peers) {
    _peers.clear();
    for (final p in peers) {
      _peers[_normalizeFp(p.fingerprint)] = p;
    }
    notifyListeners();
  }

  /// Applies one discovery event. Extracted so the identity/merge rules are unit-testable
  /// without a native bridge. Events are upserts/removals keyed by fingerprint.
  @visibleForTesting
  void applyDiscoveryEventForTesting(rust_api.DiscoveryEvent event) =>
      _applyDiscoveryEvent(event);

  void _applyDiscoveryEvent(rust_api.DiscoveryEvent event) {
    switch (event.eventType) {
      case rust_api.DiscoveryEventType.peerFound:
        final peer = event.peer;
        if (peer == null) return;
        final fp = _normalizeFp(peer.fingerprint);
        // Ignore self
        if (fp == _normalizeFp(_deviceInfo?.fingerprint ?? '')) return;
        _sessionSeenFingerprints.add(fp);
        _unconfirmedPeerFingerprints.remove(fp);
        _peers[fp] = peer;
        // mDNS now knows this device: any manual entry for the same identity is redundant.
        _manualPeers.remove(fp);
        _peerEndpointCache[fp] = PeerEndpointCacheEntry(
          fingerprint: fp,
          deviceName: peer.deviceName,
          addresses: peer.addresses,
          port: peer.port,
          endpoints: peer.endpoints,
          deviceType: peer.deviceType,
          lastSeen: DateTime.now(),
        );
        unawaited(_savePeerEndpoints());
        _flushPendingChatMessages(fp, peer);
        _syncGroupsWithDiscoveredPeer(peer);
        notifyListeners();
        break;
      case rust_api.DiscoveryEventType.peerLost:
        final fp = event.fingerprint == null ? null : _normalizeFp(event.fingerprint!);
        if (fp != null) {
          _unconfirmedPeerFingerprints.remove(fp);
          _groupSyncedPeerFingerprints.remove(fp);
          final removed = _peers.remove(fp);
          final removedManual = _manualPeers.remove(fp);
          if (removed != null || removedManual != null) {
            notifyListeners();
            if (removed != null) {
              unawaited(_fallbackToManualIfReachable(removed));
            }
          }
        }
        break;
      case rust_api.DiscoveryEventType.discoveryReset:
        _discoveryRecoveryAttempts = 0;
        // Do NOT wipe _peers to prevent UI flicker. Mark existing peers as unconfirmed
        // and allow the bounded grace timer to sweep any peer that fails to re-announce.
        _markExistingPeersUnconfirmed();
        break;
      case rust_api.DiscoveryEventType.discoveryStopped:
        _isDiscovering = false;
        notifyListeners();
        break;
    }
  }

  Future<void> updateDeviceProfile({
    required String name,
    required String type,
  }) async {
    final trimmed = name.trim();
    _customDeviceName = trimmed.isEmpty ? 'Closr Device' : trimmed;
    _deviceType = type;
    await _saveSettings();
    await _savePersistentDeviceName(_customDeviceName!);

    // Re-save the profile in Rust. The identity (key pair / fingerprint) is loaded, never
    // regenerated, so renaming cannot change who this device is or break existing pairings.
    if (_configDir != null) {
      try {
        _deviceInfo = await rust_api.initDeviceIdentity(
          configDir: _configDir!,
          deviceName: _customDeviceName,
          deviceType: _deviceType,
        );
      } catch (e) {
        debugPrint('Error reinitializing device identity: $e');
      }
    }
    notifyListeners();

    // Re-announce over mDNS asynchronously in background so UI save completes immediately
    unawaited(_reannounceServices());
  }

  Future<void> _reannounceServices() async {
    try {
      // Only the advertisement needs to change. The mDNS instance name is derived from the
      // fingerprint, so peers see the same device with an updated name (an in-place update).
      // Discovery (browsing) is unaffected by our own rename and is NOT restarted.
      if (_isListening) {
        await stopListener();
        await Future.delayed(const Duration(milliseconds: 100));
        await startListener();
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Error re-announcing services: $e');
    }
  }

  Future<void> revokeAllTrustedDevices() async {
    for (final peer in _trustedPeers.toList()) {
      try {
        await rust_api.revokeTrustedDevice(
          configDir: _configDir!,
          fingerprint: peer.fingerprint,
        );
      } catch (e) {
        debugPrint('Error revoking peer ${peer.fingerprint}: $e');
      }
    }
    await refreshTrustedPeers();
    await _removeAllFingerprintsFromGroups();
    notifyListeners();
  }

  Future<void> setSaveDirectory(String newPath) async {
    if (!isPro) return;
    if (_saveDirectory == newPath) return;
    _saveDirectory = newPath;
    await _saveSettings();
    notifyListeners();
    // Restart listener with the new directory
    if (_isListening) {
      await stopListener();
      await startListener();
    }
  }

  Future<void> setAutoAcceptTrusted(bool enabled) async {
    if (!isPro && enabled) return;
    _autoAcceptTrusted = enabled;
    await _saveSettings();
    try {
      await rust_api.setAutoAcceptTrusted(enabled: enabled);
    } catch (e) {
      debugPrint('Error calling rust_api.setAutoAcceptTrusted: $e');
    }
    _syncWindowsTrayState();
    debugPrint('[BesideState] Auto-accept trusted peers set to $enabled');
    notifyListeners();
  }

  Future<void> setStartWithWindows(bool enabled) async {
    final ok = await PlatformService.setStartWithWindows(enabled);
    if (isStoreDistribution &&
        enabled &&
        !ok &&
        await PlatformService.isPackaged()) {
      _startWithWindows = false;
    } else {
      _startWithWindows = enabled;
    }
    _startupConsentAsked = true;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setExplorerContextMenu(bool enabled) async {
    await PlatformService.setExplorerContextMenu(enabled);
    _explorerContextMenu = enabled;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> markStartupConsentAsked() async {
    _startupConsentAsked = true;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> markTrayHintShown() async {
    _trayHintShown = true;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setAutoCopyReceivedText(bool enabled) async {
    _autoCopyReceivedText = enabled;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setHideMessagePreviews(bool enabled) async {
    _hideMessagePreviews = enabled;
    await _saveSettings();
    notifyListeners();
  }

  /// Enqueues an incoming interactive transfer request, schedules a 60s expiry
  /// timer, and shows a native toast (coalescing into a summary toast if multiple
  /// requests are waiting simultaneously).
  Future<void> enqueueIncomingTransferRequest(
    rust_api.ListenerEvent event, {
    Duration expiry = BesideConstants.approvalTimeout,
  }) async {
    if (isPeerBlocked(event.peerFingerprint) ||
        isPeerInCooldown(event.peerFingerprint)) {
      final tid = event.transferId ?? '';
      if (tid.isNotEmpty) {
        try {
          await rust_api.respondToTransfer(transferId: tid, accept: false);
        } catch (_) {}
      }
      return;
    }
    final tid = event.transferId ?? BesideId.generate('rx');
    if (event.message != null &&
        (event.message!.startsWith(_groupControlPrefix) ||
            event.message!.startsWith(CallController.signalPrefix))) {
      if (event.transferId != null && event.transferId!.isNotEmpty) {
        try {
          await rust_api.respondToTransfer(transferId: tid, accept: true);
        } catch (_) {}
      }
      return;
    }
    _pendingTransferTimers.remove(tid)?.cancel();
    _pendingIncomingTransfers.removeWhere((e) => e.transferId == tid);
    _pendingIncomingTransfers.add(event);

    final chatPeerFp = _normalizeFp(event.peerFingerprint ?? '');
    if (chatPeerFp.isNotEmpty) {
      final isText = (event.fileName == 'Direct Message') ||
          (event.fileName?.contains('beside_text_') ?? false) ||
          (event.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);
      final isMultiFileBatch = (event.isBatch == true) && ((event.batchTotalFiles ?? 1) > 1);
      final isAllImg = !isText && (
          (event.fileName?.toLowerCase().endsWith('.jpg') ?? false) ||
          (event.fileName?.toLowerCase().endsWith('.png') ?? false) ||
          (event.fileName?.toLowerCase().endsWith('.jpeg') ?? false) ||
          (event.fileName?.toLowerCase().endsWith('.webp') ?? false) ||
          (event.fileName?.toLowerCase().endsWith('.gif') ?? false)
      );
      final chatType = isText
          ? ChatMessageType.text
          : (isAllImg ? ChatMessageType.photo : (isMultiFileBatch ? ChatMessageType.folder : ChatMessageType.file));

      final previewContent = isText ? (event.message ?? 'Direct Message') : null;
      String targetConversationFp = chatPeerFp;
      String? displayPreview = previewContent;
      final groupEnv = _tryParseGroupMessageEnvelope(previewContent);
      if (groupEnv != null) {
        if (groupEnv.groupId != null && groupEnv.groupId!.isNotEmpty) {
          targetConversationFp = groupEnv.groupId!;
        }
        displayPreview = groupEnv.text.isNotEmpty ? groupEnv.text : 'Direct Message';
      } else if (!isText) {
        final route = _pendingIncomingGroupFileRoutes[chatPeerFp];
        if (route != null && DateTime.now().isBefore(route.expiresAt)) {
          targetConversationFp = route.groupId;
        }
      }
      addChatMessage(ChatMessage(
        id: tid,
        conversationFingerprint: targetConversationFp,
        senderFingerprint: chatPeerFp,
        senderName: event.peerDeviceName ?? 'Closr Device',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: chatType,
        text: displayPreview,
        fileName: event.fileName ?? (isText ? 'Direct Message' : 'File'),
        fileSize: event.fileSize?.toInt() ?? 0,
        isFolder: isMultiFileBatch,
        fileCount: event.batchTotalFiles ?? 1,
        status: ChatMessageStatus.waitingApproval,
        transferId: tid,
      ));
    }

    _pendingTransferTimers[tid] = Timer(expiry, () {
      final idx = _pendingIncomingTransfers.indexWhere((e) => e.transferId == tid);
      if (idx != -1) {
        final expired = _pendingIncomingTransfers.removeAt(idx);
        _markIncomingResolved(tid);
        final peerFp = expired.peerFingerprint;
        if (peerFp != null && peerFp.isNotEmpty) {
          updateChatMessage(peerFp, tid, (m) {
            m.status = ChatMessageStatus.declined;
            m.errorMessage = 'Transfer timed out';
          });
        }
        _expiredIncomingTransfers.insert(0, expired);
        if (_expiredIncomingTransfers.length > 20) {
          _expiredIncomingTransfers.removeRange(20, _expiredIncomingTransfers.length);
        }
        PlatformService.dismissWindowsToast(tag: 'rx_$tid');
        _syncWindowsTrayState();
        notifyListeners();
      }
      _pendingTransferTimers.remove(tid);
    });

    final previewBody = formatIncomingToastBody(event);

    final sender = event.peerDeviceName ?? 'Paired Device';
    if (_pendingIncomingTransfers.length == 1) {
      await PlatformService.showIncomingTransferToast(
        transferId: tid,
        title: 'Incoming from $sender',
        body: previewBody,
      );
    } else {
      await PlatformService.showPendingSummaryToast(
        pendingCount: _pendingIncomingTransfers.length,
        latestSender: sender,
      );
    }
    _syncWindowsTrayState();
    notifyListeners();
  }

  rust_api.ListenerEvent? _removePendingIncomingTransfer(String? transferId) {
    if (transferId != null && transferId.isNotEmpty) {
      _pendingTransferTimers.remove(transferId)?.cancel();
      PlatformService.dismissWindowsToast(tag: 'rx_$transferId');
      _markIncomingResolved(transferId);
      final idx = _pendingIncomingTransfers.indexWhere((e) => e.transferId == transferId);
      if (idx != -1) {
        final removed = _pendingIncomingTransfers.removeAt(idx);
        if (_pendingIncomingTransfers.isEmpty) {
          PlatformService.dismissWindowsToast(tag: 'rx_summary');
        }
        return removed;
      }
      // Unknown ID (e.g. an auto-accepted transfer finishing): never remove an
      // unrelated pending request.
      return null;
    }
    if (_pendingIncomingTransfers.isNotEmpty) {
      final first = _pendingIncomingTransfers.removeAt(0);
      final firstId = first.transferId;
      if (firstId != null) {
        _pendingTransferTimers.remove(firstId)?.cancel();
        PlatformService.dismissWindowsToast(tag: 'rx_$firstId');
        _markIncomingResolved(firstId);
      }
      if (_pendingIncomingTransfers.isEmpty) {
        PlatformService.dismissWindowsToast(tag: 'rx_summary');
      }
      return first;
    }
    return null;
  }

  void dismissExpiredTransfers() {
    if (_expiredIncomingTransfers.isEmpty) return;
    _expiredIncomingTransfers.clear();
    notifyListeners();
  }

  void dismissExpiredTransfer(String? transferId) {
    if (transferId == null) {
      dismissExpiredTransfers();
      return;
    }
    _expiredIncomingTransfers.removeWhere((e) => e.transferId == transferId);
    notifyListeners();
  }

  void _cacheReceivedText(String transferId, String content) {
    if (transferId.isEmpty) return;
    _receivedTextByTransferId.remove(transferId);
    _receivedTextByTransferId[transferId] = content;
    while (_receivedTextByTransferId.length >
        BesideConstants.maxCachedReceivedTexts) {
      _receivedTextByTransferId.remove(_receivedTextByTransferId.keys.first);
    }
  }

  @visibleForTesting
  void cacheReceivedTextForTesting(String transferId, String content) {
    _cacheReceivedText(transferId, content);
  }

  @visibleForTesting
  Map<String, String> get receivedTextCacheForTesting =>
      Map.unmodifiable(_receivedTextByTransferId);

  /// Handles native Windows toast activation callbacks (`Accept`, `Decline`,
  /// `Copy`, `Open`, `Open folder`, `View`) even while the main window is hidden.
  Future<void> handleToastAction(Map<String, String> payload) async {
    final action = payload['action'] ?? '';
    final transferId = payload['transferId'] ?? '';
    final path = payload['path'] ?? '';

    switch (action) {
      case 'accept':
        if (transferId.isNotEmpty) {
          await confirmIncomingTransfer(transferId, true);
        } else if (activeIncomingTransfer?.transferId != null) {
          await confirmIncomingTransfer(activeIncomingTransfer!.transferId!, true);
        }
        break;
      case 'decline':
        if (transferId.isNotEmpty) {
          await confirmIncomingTransfer(transferId, false);
        } else if (activeIncomingTransfer?.transferId != null) {
          await confirmIncomingTransfer(activeIncomingTransfer!.transferId!, false);
        }
        break;
      case 'copy':
        final textToCopy = (transferId.isNotEmpty
                ? _receivedTextByTransferId[transferId]
                : null) ??
            _lastReceivedMessage?.content;
        if (textToCopy != null && textToCopy.isNotEmpty) {
          try {
            await Clipboard.setData(ClipboardData(text: textToCopy));
            HapticFeedback.lightImpact();
          } catch (e) {
            debugPrint('[BesideState] Error copying toast text to clipboard: $e');
          }
        }
        if (_lastReceivedMessage != null &&
            (transferId.isEmpty || _lastReceivedMessage!.transferId == transferId)) {
          _lastReceivedMessage = null;
        }
        _markCompletionDialogDismissed(transferId);
        break;
      case 'open_file':
        _markCompletionDialogDismissed(transferId);
        if (path.isNotEmpty) {
          await PlatformService.openFile(path);
        }
        break;
      case 'open_folder':
        _markCompletionDialogDismissed(transferId);
        if (path.isNotEmpty) {
          final dir = Directory(path);
          if (dir.existsSync()) {
            await PlatformService.openExplorer(dir.path);
          } else {
            final parent = File(path).parent;
            await PlatformService.openExplorer(parent.path);
          }
        } else if (_saveDirectory != null) {
          await PlatformService.openExplorer(_saveDirectory!);
        }
        break;
      case 'view_text':
      case 'open_app':
        await PlatformService.showWindow();
        notifyListeners();
        break;
    }
  }

  Future<void> setReceivingPaused(bool paused) async {
    _isReceivingPaused = paused;
    if (paused) {
      await stopListener();
    } else {
      await startListener();
    }
    await _saveSettings();
    _syncWindowsTrayState();
    notifyListeners();
  }

  Future<void> togglePauseReceiving() => setReceivingPaused(!_isReceivingPaused);

  String computeTrayTooltip() {
    if (activeJob != null && activeJob!.isActive) {
      final dir = activeJob!.direction == TransferDirection.receiving
          ? 'Receiving'
          : 'Sending';
      final pct = (activeJob!.progress * 100).round();
      return 'Closr — $dir ($pct%)';
    }
    if (_isReceivingPaused || !_isListening) {
      return 'Closr — Receiving paused';
    }
    if (_autoAcceptTrusted && isPro) {
      return 'Closr — Ready to receive (Auto-accept ON)';
    }
    return 'Closr — Ready to receive';
  }

  void _syncWindowsTrayState() {
    PlatformService.updateTrayState(
      receivingPaused: _isReceivingPaused || !_isListening,
      autoAccept: _autoAcceptTrusted && isPro,
      tooltip: computeTrayTooltip(),
      updateAvailableVersion:
          (!isStoreDistribution && hasUnacknowledgedUpdate)
              ? _latestReleaseInfo?.version
              : null,
    );
  }

  @visibleForTesting
  void configureStartupStateForTesting({
    required bool initialized,
    required bool startWithWindows,
    required bool startupConsentAsked,
    bool trayHintShown = false,
    bool explorerContextMenu = true,
    bool receivingPaused = false,
    bool isListening = true,
  }) {
    _initialized = initialized;
    _startWithWindows = startWithWindows;
    _startupConsentAsked = startupConsentAsked;
    _trayHintShown = trayHintShown;
    _explorerContextMenu = explorerContextMenu;
    _isReceivingPaused = receivingPaused;
    _isListening = isListening;
    notifyListeners();
  }

  Future<void> refreshTrustedPeers() async {
    if (_configDir == null) return;
    try {
      _trustedPeers = await rust_api.listTrustedDevices(configDir: _configDir!);
      // Update trust state of discovered and manual peers live
      final trustedFps = _trustedPeers.map((p) => _normalizeFp(p.fingerprint)).toSet();
      for (final key in _peers.keys) {
        final current = _peers[key]!;
        final nowTrusted = trustedFps.contains(_normalizeFp(current.fingerprint));
        if (current.isTrusted != nowTrusted) {
          _peers[key] = rust_api.DiscoveredPeerCard(
            instanceName: current.instanceName,
            deviceName: current.deviceName,
            fingerprint: current.fingerprint,
            addresses: current.addresses,
            port: current.port,
            pairingOpen: current.pairingOpen,
            isTrusted: nowTrusted,
            deviceType: current.deviceType,
            endpoints: current.endpoints,
          );
        }
      }
      for (final key in _manualPeers.keys) {
        final current = _manualPeers[key]!;
        final nowTrusted = trustedFps.contains(_normalizeFp(current.fingerprint));
        if (current.isTrusted != nowTrusted) {
          _manualPeers[key] = rust_api.DiscoveredPeerCard(
            instanceName: current.instanceName,
            deviceName: current.deviceName,
            fingerprint: current.fingerprint,
            addresses: current.addresses,
            port: current.port,
            pairingOpen: current.pairingOpen,
            isTrusted: nowTrusted,
            deviceType: current.deviceType,
            endpoints: current.endpoints,
          );
        }
      }
      notifyListeners();
      await _probeCachedTrustedPeers();
    } catch (e) {
      debugPrint('Error refreshing trusted devices: $e');
    }
  }

  Future<void> revokeDevice(String fingerprint) async {
    if (_configDir == null) return;
    try {
      await rust_api.revokeTrustedDevice(
        configDir: _configDir!,
        fingerprint: fingerprint,
      );
      await refreshTrustedPeers();
      await _removeFingerprintFromGroups(fingerprint);
    } catch (e) {
      debugPrint('Error revoking device: $e');
    }
  }

  Timer? _discoveryRecoveryTimer;
  int _discoveryRecoveryAttempts = 0;

  void _scheduleDiscoveryRecovery() {
    _discoveryRecoveryTimer?.cancel();
    if (_isBackgrounded || !_initialized) return;

    _discoveryRecoveryAttempts++;
    final delaySeconds = (1 << (_discoveryRecoveryAttempts - 1).clamp(0, 4)).clamp(1, 30);
    _discoveryRecoveryTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (!_isDiscovering && !_isBackgrounded && _initialized) {
        debugPrint('[BesideState] Auto-recovering discovery stream (attempt $_discoveryRecoveryAttempts, delay ${delaySeconds}s)');
        await startDiscovery();
      }
    });
  }

  Future<void> startDiscovery() async {
    if (_configDir == null || _isDiscovering) return;
    try {
      _discoverySub?.cancel();
      _discoverySub = null;
      final stream = rust_api.startDiscoveryStream(configDir: _configDir!);
      _isDiscovering = true;
      notifyListeners();

      _discoverySub = stream.listen(
        _applyDiscoveryEvent,
        onError: (e) {
          debugPrint('Discovery stream error: $e');
          _isDiscovering = false;
          _discoverySub = null;
          notifyListeners();
          _scheduleDiscoveryRecovery();
        },
        onDone: () {
          debugPrint('Discovery stream completed');
          _isDiscovering = false;
          _discoverySub = null;
          notifyListeners();
          _scheduleDiscoveryRecovery();
        },
      );
    } catch (e) {
      debugPrint('Error starting discovery: $e');
      _isDiscovering = false;
      _discoverySub = null;
      notifyListeners();
      _scheduleDiscoveryRecovery();
    }
  }

  Future<void> stopDiscovery() async {
    _discoveryRecoveryTimer?.cancel();
    _unconfirmedPeerSweepTimer?.cancel();
    try {
      final sub = _discoverySub;
      _discoverySub = null;
      try {
        await rust_api.stopDiscoveryStream();
      } catch (e) {
        debugPrint('Error calling stopDiscoveryStream: $e');
      }
      if (sub != null) {
        await sub.cancel().timeout(const Duration(milliseconds: 300), onTimeout: () {});
      }
      _isDiscovering = false;
      // Clear stale peers when discovery stops so open chat screens reflect offline status
      _unconfirmedPeerFingerprints.clear();
      _peers.clear();
      notifyListeners();
    } catch (e) {
      debugPrint('Error stopping discovery: $e');
    }
  }

  int _consecutiveStaleBindingChecks = 0;
  DateTime? _lastRebindAt;
  bool _rebindDeferredDueToTransfer = false;
  bool _rebindInFlight = false;
  Timer? _postRebindRefreshTimer;
  Future<bool> Function()? _customBindingStaleChecker;
  Future<void> Function()? _customRebindExecutor;

  @visibleForTesting
  int get consecutiveStaleBindingChecksForTesting => _consecutiveStaleBindingChecks;

  @visibleForTesting
  bool get rebindDeferredDueToTransferForTesting => _rebindDeferredDueToTransfer;

  @visibleForTesting
  void setListeningForTesting(bool value) {
    _isListening = value;
    notifyListeners();
  }

  @visibleForTesting
  void setBindingStaleCheckerForTesting(Future<bool> Function()? checker) {
    _customBindingStaleChecker = checker;
  }

  @visibleForTesting
  void setRebindExecutorForTesting(Future<void> Function()? executor) {
    _customRebindExecutor = executor;
  }

  @visibleForTesting
  Future<void> checkBindingAndMaybeRebindForTesting({
    DateTime? nowOverride,
    bool immediateOnStale = false,
  }) =>
      _checkBindingAndMaybeRebind(
        nowOverride: nowOverride,
        immediateOnStale: immediateOnStale,
      );

  /// Test hook: runs the same logic as an OS network event, without the debounce timer.
  @visibleForTesting
  Future<void> triggerPlatformNetworkChangeForTesting(String event) async {
    if (!_initialized) return;
    _noteNetworkEvent(event);
    await _reconcileAfterNetworkEvent(event, refresh: false);
  }

  @visibleForTesting
  bool get networkLostSinceBindForTesting => _networkLostSinceBind;

  @visibleForTesting
  bool get offlineListenerRecoveryTimerActiveForTesting =>
      _offlineListenerRecoveryTimer != null &&
      _offlineListenerRecoveryTimer!.isActive;

  @visibleForTesting
  int get offlineListenerRecoveryAttemptForTesting => _offlineListenerRecoveryAttempt;

  @visibleForTesting
  void setNetworkMonitorForTesting(NetworkChangeMonitor monitor) {
    _networkMonitor.stop();
    _networkMonitor = monitor;
  }

  @visibleForTesting
  void handlePlatformNetworkChangeForTesting(String event) =>
      _handlePlatformNetworkChange(event);

  // -------------------------------------------------------------------------
  // OS network-change driven lifecycle (Windows IP Helper notifications)
  // -------------------------------------------------------------------------

  NetworkChangeMonitor _networkMonitor = createPlatformNetworkChangeMonitor();
  Timer? _networkChangeDebounceTimer;
  Timer? _offlineListenerRecoveryTimer;
  int _offlineListenerRecoveryAttempt = 0;

  /// True once the OS reported the network was lost while the listener was (believed)
  /// healthy. A loss followed by a reconnect to the SAME address looks identical to
  /// "nothing changed" to the IP-based staleness check, yet the OS has dropped the
  /// multicast group membership and the advertiser's sockets, so the next
  /// reconnect event must rebind unconditionally.
  bool _networkLostSinceBind = false;

  void _startNetworkMonitor() {
    _networkMonitor.start(_handlePlatformNetworkChange);
  }

  /// Records an OS network event synchronously (the reconcile itself is debounced, and
  /// a coalesced lost+available pair must not lose the "lost" information).
  void _noteNetworkEvent(String event) {
    if (event == 'lost') {
      _networkLostSinceBind = true;
    }
    if (!_isListening && !_isReceivingPaused) {
      _scheduleOfflineListenerRecovery();
    }
  }

  void _scheduleOfflineListenerRecovery() {
    _offlineListenerRecoveryTimer?.cancel();
    _offlineListenerRecoveryAttempt = 0;
    _runOfflineListenerRecoveryStep();
  }

  void _runOfflineListenerRecoveryStep() {
    if (!_initialized || _isListening || _isReceivingPaused) {
      _offlineListenerRecoveryTimer?.cancel();
      _offlineListenerRecoveryTimer = null;
      return;
    }

    _offlineListenerRecoveryAttempt++;
    // Progressive schedule to absorb the DHCP lease delay after the link comes up.
    // Bounded: further recovery is driven by the next OS network event, not by a timer.
    const delays = [350, 700, 1400, 2500, 4000];
    final delayMs = delays[(_offlineListenerRecoveryAttempt - 1).clamp(0, delays.length - 1)];

    _offlineListenerRecoveryTimer = Timer(Duration(milliseconds: delayMs), () async {
      if (!_initialized || _isListening || _isReceivingPaused) return;

      debugPrint('[BesideState] Offline listener recovery check (attempt $_offlineListenerRecoveryAttempt)');
      await _checkBindingAndMaybeRebind(immediateOnStale: true);

      if (_isListening) {
        debugPrint('[BesideState] Offline listener recovery succeeded, triggering refreshDiscovery()');
        _offlineListenerRecoveryTimer?.cancel();
        _offlineListenerRecoveryTimer = null;
        if (!_isRefreshing) {
          await refreshDiscovery();
        }
      } else if (_offlineListenerRecoveryAttempt < 5) {
        _runOfflineListenerRecoveryStep();
      }
    });
  }

  /// Reconciles the listener/advertiser and discovery after an OS network event.
  Future<void> _reconcileAfterNetworkEvent(
    String event, {
    bool refresh = true,
  }) async {
    if (!_initialized) return;
    if (!_isReceivingPaused) {
      final transferActive = hasActiveTransfers;
      if (_networkLostSinceBind && event != 'lost' && _isListening) {
        // Same-address reconnect (or switch back): force a fresh bind + advertiser.
        _networkLostSinceBind = false;
        if (transferActive) {
          _rebindDeferredDueToTransfer = true;
        } else {
          await _executeRebindAndDiscoveryRestart();
        }
      } else {
        await _checkBindingAndMaybeRebind(immediateOnStale: true);
      }
    }
    // Windows keeps discovery running while the window is unfocused / in the tray, so
    // focus must not gate the reconcile there.
    if (refresh && !_isRefreshing) {
      await refreshDiscovery();
    }
  }

  void _handlePlatformNetworkChange(String event) {
    if (!_initialized) return;
    _noteNetworkEvent(event);
    _networkChangeDebounceTimer?.cancel();
    _networkChangeDebounceTimer = Timer(const Duration(milliseconds: 350), () async {
      if (!_initialized) return;
      debugPrint('[BesideState] Platform network change ($event): reconciling listener and discovery');
      await _reconcileAfterNetworkEvent(event);
    });
  }

  Future<void> _checkBindingAndMaybeRebind({
    DateTime? nowOverride,
    bool immediateOnStale = false,
  }) async {
    if (_isReceivingPaused || _rebindInFlight) return;
    try {
      final stale = _customBindingStaleChecker != null
          ? await _customBindingStaleChecker!()
          : await rust_api.isListenerBindingStale(bindMode: 'lan');
      if (stale) {
        _consecutiveStaleBindingChecks++;
      } else {
        _consecutiveStaleBindingChecks = 0;
        _rebindDeferredDueToTransfer = false;
        return;
      }

      final now = nowOverride ?? DateTime.now();
      final isTransferActive = hasActiveTransfers;

      if (!_isListening || immediateOnStale) {
        if (isTransferActive) {
          _rebindDeferredDueToTransfer = true;
          return;
        }
        _lastRebindAt = now;
        _consecutiveStaleBindingChecks = 0;
        _rebindDeferredDueToTransfer = false;
        await _executeRebindAndDiscoveryRestart();
        return;
      }

      final decision = RebindDecisionEvaluator.evaluate(
        isStale: stale,
        consecutiveStaleCount: _consecutiveStaleBindingChecks,
        isTransferActive: isTransferActive,
        lastRebindAt: _lastRebindAt,
        now: now,
      );

      switch (decision) {
        case RebindAction.rebindNow:
          debugPrint('[BesideState] Stale binding confirmed on multiple checks: rebinding listener and restarting discovery');
          _lastRebindAt = now;
          _consecutiveStaleBindingChecks = 0;
          _rebindDeferredDueToTransfer = false;
          await _executeRebindAndDiscoveryRestart();
          break;
        case RebindAction.deferTransferInProgress:
          debugPrint('[BesideState] Rebind needed but deferred: active transfer in progress');
          _rebindDeferredDueToTransfer = true;
          break;
        case RebindAction.none:
          break;
      }
    } catch (_) {}
  }

  void _maybeTriggerDeferredRebind() {
    if (_rebindDeferredDueToTransfer && !hasActiveTransfers) {
      debugPrint('[BesideState] Active transfer finished: executing deferred listener rebind');
      _rebindDeferredDueToTransfer = false;
      unawaited(_executeRebindAndDiscoveryRestart());
    }
  }

  Future<void> _executeRebindAndDiscoveryRestart() async {
    if (_rebindInFlight) return;
    _rebindInFlight = true;
    try {
      if (_customRebindExecutor != null) {
        await _customRebindExecutor!();
        return;
      }
      await stopListener();
      await Future.delayed(const Duration(milliseconds: 50));
      if (!_isReceivingPaused) {
        await startListener();
      }
      await stopDiscovery();
      await Future.delayed(const Duration(milliseconds: 100));
      if (!_isBackgrounded || _backgroundVisibility || (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)) {
        await startDiscovery();
      }
      unawaited(_probeCachedTrustedPeers());
      unawaited(_probeDisconnectedSessionPeers());
      _postRebindRefreshTimer?.cancel();
      _postRebindRefreshTimer = Timer(const Duration(seconds: 3), () {
        if (!_initialized) return;
        unawaited(refreshDiscovery());
      });
    } finally {
      _rebindInFlight = false;
    }
  }

  /// Reconciles discovery state reliably:
  /// 1. If discovery isn't running, starts it.
  /// 2. Calls Rust's active reconciliation to re-query mDNS and TCP-probe every endpoint.
  /// 3. Removes stale devices while preserving active devices without UI flickering.
  /// 4. Checks if our listener IP became stale with hysteresis and restarts if needed.
  /// 5. Validates manual IP peers so stale manual entries are cleaned up.
  Future<void> refreshDiscovery() async {
    if (_isRefreshing) return;
    _isRefreshing = true;
    notifyListeners();

    try {
      if (!_isDiscovering || _discoverySub == null) {
        await startDiscovery();
      } else {
        try {
          await rust_api.refreshDiscovery();
        } catch (e) {
          debugPrint('Error calling rust_api.refreshDiscovery: $e, restarting discovery stream');
          await stopDiscovery();
          await Future.delayed(const Duration(milliseconds: 100));
          await startDiscovery();
        }
      }

      // Check if host network changed and listener needs rebinding (with hysteresis and transfer protection)
      await _checkBindingAndMaybeRebind();

      // Verify manual peers concurrently; prune any entries (including paired ones) that fail TCP connection
      await _pruneUnreachableManualPeers();

      await refreshTrustedPeers();
      await loadDeviceGroups();
      await _probeDisconnectedSessionPeers();
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  Future<void> startListener({String bindMode = 'lan'}) async {
    if (_configDir == null || _saveDirectory == null) return;
    try {
      await _listenerSub?.cancel();
      final stream = rust_api.startAppListener(
        configDir: _configDir!,
        saveDir: _saveDirectory!,
        bindMode: bindMode,
        port: null, // Ephemeral port
        autoAcceptTrusted: _autoAcceptTrusted,
      );
      _isListening = true;

      // Rust reports the real outcome through the stream: `listening` once the socket is
      // bound and advertised, `stopped` (with an error) when the start failed, e.g. no
      // LAN address yet because Wi-Fi is not connected. Callers (rebind / offline
      // recovery) must not read `_isListening` before that outcome is known.
      final startOutcome = Completer<bool>();
      void settleStart(bool ok) {
        if (!startOutcome.isCompleted) startOutcome.complete(ok);
      }

      _listenerSub = stream.listen(
        (event) async {
          switch (event.eventType) {
            case rust_api.ListenerEventType.listening:
              settleStart(true);
              _boundAddress = event.boundAddress;
              _listenerPort = event.port;
              _syncWindowsTrayState();
              notifyListeners();
              break;
            case rust_api.ListenerEventType.incomingPairing:
              if (isPeerBlocked(event.peerFingerprint) ||
                  isPeerInCooldown(event.peerFingerprint)) {
                final sid = event.sessionId ?? '';
                if (sid.isNotEmpty) {
                  try {
                    await rust_api.respondToPairing(sessionId: sid, confirmed: false);
                  } catch (_) {}
                }
                break;
              }
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                _recordPeerPresence(
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? 'Closr Device',
                  address: event.boundAddress,
                  isTrusted: false,
                );
              }
              _activeIncomingPairing = event;
              notifyListeners();
              break;
            case rust_api.ListenerEventType.pairingCompleted:
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                _recordPeerPresence(
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? 'Closr Device',
                  address: event.boundAddress,
                  isTrusted: event.success == true,
                );
              }
              _activeIncomingPairing = null;
              if (event.success == true) {
                refreshTrustedPeers();
              }
              notifyListeners();
              break;
            case rust_api.ListenerEventType.incomingTransfer:
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                _recordPeerPresence(
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? 'Closr Device',
                  address: event.boundAddress,
                  isTrusted: event.isTrusted ?? false,
                );
              }
              await handleIncomingTransferEvent(event);
              break;
            case rust_api.ListenerEventType.transferProgress:
              final targetRxJob = (event.transferId != null ? _activeJobs[event.transferId] : null) ??
                  (_activeJobs.values.firstWhere(
                    (j) => j.direction == TransferDirection.receiving && j.isActive,
                    orElse: () => activeJob ?? _activeJobs.values.first,
                  ));
              if (targetRxJob.direction == TransferDirection.receiving) {
                final transferred = event.bytesTransferred?.toInt() ?? targetRxJob.bytesTransferred;
                final total = event.totalBytes?.toInt() ?? targetRxJob.totalBytes;
                final speed = event.speedMbps ?? 0.0;
                targetRxJob.bytesTransferred = transferred;
                if (total > 0) targetRxJob.totalBytes = total;
                targetRxJob.speedMbps = speed;
                targetRxJob.status = TransferJobStatus.transferring;
                targetRxJob.message = 'Receiving ${targetRxJob.title}';

                final tid = event.transferId ?? targetRxJob.id;
                final peerFp = targetRxJob.peerFingerprint;
                if (peerFp.isNotEmpty) {
                  updateChatMessage(peerFp, tid, (m) {
                    m.status = ChatMessageStatus.transferring;
                    m.progress = total > 0 ? (transferred / total).clamp(0.0, 1.0) : 0.0;
                    m.speedMbps = speed;
                  });
                }

                _syncWindowsTrayState();
                notifyListeners();
              }
              break;
            case rust_api.ListenerEventType.transferCompleted:
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                _recordPeerPresence(
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? 'Closr Device',
                  address: event.boundAddress,
                  isTrusted: event.isTrusted ?? false,
                );
              }
              await handleTransferCompletedEvent(event);
              break;
            case rust_api.ListenerEventType.transferDeclined:
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                _recordPeerPresence(
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? 'Closr Device',
                  address: event.boundAddress,
                );
                final tid = event.transferId ?? activeJob?.id;
                if (tid != null && tid.isNotEmpty) {
                  updateChatMessage(event.peerFingerprint!, tid, (m) {
                    m.status = ChatMessageStatus.declined;
                    m.errorMessage = 'Transfer declined';
                  });
                }
              }
              final declinedRxJob = (event.transferId != null ? _activeJobs[event.transferId] : null) ??
                  (_activeJobs.values.any((j) => j.direction == TransferDirection.receiving)
                      ? _activeJobs.values.firstWhere((j) => j.direction == TransferDirection.receiving)
                      : null);
              if (declinedRxJob != null && declinedRxJob.direction == TransferDirection.receiving) {
                declinedRxJob.status = TransferJobStatus.declined;
                declinedRxJob.message = 'Transfer declined';
              }
              _recordReceiveOutcome(
                event.transferId,
                const ReceiveOutcome(
                  status: TransferJobStatus.declined,
                  message: 'Transfer declined',
                ),
              );
              _removePendingIncomingTransfer(event.transferId);
              _syncWindowsTrayState();
              _scheduleActiveJobAutoDismiss(null, event.transferId);
              notifyListeners();
              break;
            case rust_api.ListenerEventType.transferFailed:
              if (event.peerFingerprint != null && event.peerFingerprint!.isNotEmpty) {
                final tid = event.transferId ?? activeJob?.id;
                if (tid != null && tid.isNotEmpty) {
                  updateChatMessage(event.peerFingerprint!, tid, (m) {
                    m.status = ChatMessageStatus.failed;
                    m.errorMessage = event.error ?? 'Transfer failed';
                  });
                }
              }
              final failedRxJob = (event.transferId != null ? _activeJobs[event.transferId] : null) ??
                  (_activeJobs.values.any((j) => j.direction == TransferDirection.receiving)
                      ? _activeJobs.values.firstWhere((j) => j.direction == TransferDirection.receiving)
                      : null);
              if (failedRxJob != null && failedRxJob.direction == TransferDirection.receiving) {
                failedRxJob.status = TransferJobStatus.failed;
                failedRxJob.error = event.error ?? 'Transfer failed';
                failedRxJob.message = 'Transfer failed';
              }
              _recordReceiveOutcome(
                event.transferId,
                ReceiveOutcome(
                  status: TransferJobStatus.failed,
                  message: 'Transfer failed',
                  error: event.error ?? 'Transfer failed',
                ),
              );
              _removePendingIncomingTransfer(event.transferId);
              await PlatformService.showFailureNotification(
                title: 'Transfer Failed',
                message: event.error ?? 'Transfer encountered an error',
                failedFiles: event.failedFiles,
                transferId: event.transferId,
              );
              _syncWindowsTrayState();
              _scheduleActiveJobAutoDismiss(null, event.transferId);
              notifyListeners();
              break;
            case rust_api.ListenerEventType.stopped:
              settleStart(false);
              _isListening = false;
              _boundAddress = null;
              _listenerPort = null;
              notifyListeners();
              break;
          }
        },
        onError: (e) {
          debugPrint('Listener stream error: $e');
          settleStart(false);
          _isListening = false;
          notifyListeners();
        },
      );
      // Bounded wait; on timeout keep the optimistic value (slow bind is not a failure).
      await startOutcome.future.timeout(
        const Duration(seconds: 1),
        onTimeout: () => _isListening,
      );
    } catch (e) {
      debugPrint('Error starting listener: $e');
      _isListening = false;
      notifyListeners();
    }
  }

  /// Processes an incoming transfer event: if eligible for auto-accept from a
  /// paired device, starts receiving immediately without prompting; otherwise
  /// enqueues an interactive prompt request.
  Future<void> handleIncomingTransferEvent(
    rust_api.ListenerEvent event, {
    Duration expiry = BesideConstants.approvalTimeout,
  }) async {
    if (isPeerBlocked(event.peerFingerprint) ||
        isPeerInCooldown(event.peerFingerprint)) {
      final tid = event.transferId ?? '';
      debugPrint(
        '[BesideState] Auto-declined incoming transfer $tid from blocked/cooldown peer ${event.peerFingerprint}',
      );
      if (tid.isNotEmpty) {
        try {
          await rust_api.respondToTransfer(transferId: tid, accept: false);
        } catch (_) {}
      }
      return;
    }
    if (event.message != null &&
        (event.message!.startsWith(_groupControlPrefix) ||
            event.message!.startsWith(CallController.signalPrefix))) {
      final tid = event.transferId ?? '';
      if (tid.isNotEmpty) {
        try {
          await rust_api.respondToTransfer(transferId: tid, accept: true);
        } catch (_) {}
      }
      return;
    }
    if (shouldAutoAcceptIncomingEvent(event)) {
      final isText = (event.fileName == 'Direct Message') ||
          (event.fileName?.contains('beside_text_') ?? false) ||
          (event.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);
      debugPrint(
          '[BesideState] Auto-accepted transfer ${event.transferId} from trusted peer ${event.peerFingerprint} (isText=$isText)');
      final dispName = isText
          ? 'Direct Message'
          : (event.isBatch == true
              ? 'Batch (${event.batchTotalFiles ?? 1} files)'
              : (event.fileName ?? 'File'));
      final totalBytes = event.fileSize?.toInt() ?? 0;
      final rxJobId = event.transferId ?? BesideId.generate('rx');
      final newRxJob = ActiveTransferJob(
        id: rxJobId,
        direction: TransferDirection.receiving,
        peerName: event.peerDeviceName ?? 'Closr Device',
        peerFingerprint: event.peerFingerprint ?? '',
        title: dispName,
        isBatch: event.isBatch ?? false,
        totalFiles: event.batchTotalFiles ?? 1,
        totalBytes: totalBytes,
        isTextMessage: isText,
        status: TransferJobStatus.transferring,
        message: isText
            ? 'Receiving message from ${event.peerDeviceName ?? "Peer"}...'
            : 'Receiving from ${event.peerDeviceName ?? "Peer"}...',
      );
      _setActiveJob(rxJobId, newRxJob);
      _syncWindowsTrayState();
      notifyListeners();
    } else {
      await enqueueIncomingTransferRequest(event, expiry: expiry);
    }
  }

  /// Processes a completed incoming transfer event, recording history and
  /// showing a native completion toast (`Open` / `Open folder` / `Copy`).
  Future<void> handleTransferCompletedEvent(
    rust_api.ListenerEvent event, {
    Duration autoDismissDelay = const Duration(milliseconds: 2500),
  }) async {
    final rxJob = (event.transferId != null ? _activeJobs[event.transferId] : null) ??
        (_activeJobs.values.any((j) => j.direction == TransferDirection.receiving)
            ? _activeJobs.values.firstWhere((j) => j.direction == TransferDirection.receiving)
            : null);
    final unwrappedEventMsg = _tryParseGroupMessageEnvelope(event.message)?.text ?? event.message;
    if (rxJob != null && rxJob.direction == TransferDirection.receiving) {
      rxJob.status = TransferJobStatus.completed;
      rxJob.bytesTransferred = rxJob.totalBytes;
      rxJob.message = unwrappedEventMsg ?? 'Received successfully';
    }
    _recordReceiveOutcome(
      event.transferId,
      ReceiveOutcome(
        status: TransferJobStatus.completed,
        totalBytes: (rxJob?.id == event.transferId
                ? rxJob?.totalBytes
                : null) ??
            event.fileSize?.toInt() ??
            0,
        message: unwrappedEventMsg ?? 'Received successfully',
      ),
    );
    _removePendingIncomingTransfer(event.transferId);

    final savedPath = event.savedPath;
    final fileName = event.fileName ?? '';
    final isText = fileName == 'Direct Message' ||
        fileName.startsWith('beside_text_') ||
        (savedPath != null && savedPath.contains('beside_text_')) ||
        (rxJob?.isTextMessage == true);

    String? messageContent = isText ? event.message : null;
    if (isText && savedPath != null) {
      try {
        final f = File(savedPath);
        if (f.existsSync()) {
          messageContent = await f.readAsString();
          try {
            f.deleteSync();
          } catch (_) {}
        }
      } catch (e) {
        debugPrint('[BesideState] Error reading text message: $e');
      }
    }

    final tid = event.transferId ?? BesideId.generate('rx');
    final chatPeerFp = _normalizeFp(event.peerFingerprint ?? '');
    String targetConversationFp = chatPeerFp;

    if (isText && messageContent != null && messageContent.startsWith(CallController.signalPrefix)) {
      final senderPeer = _peers[chatPeerFp] ??
          _manualPeers[chatPeerFp] ??
          rust_api.DiscoveredPeerCard(
            instanceName: event.peerDeviceName ?? 'Closr Device',
            deviceName: event.peerDeviceName ?? 'Closr Device',
            fingerprint: chatPeerFp,
            addresses: event.boundAddress != null ? [event.boundAddress!] : const [],
            port: 61734,
            pairingOpen: false,
            isTrusted: true,
            deviceType: 'unknown',
            endpoints: event.boundAddress != null ? [event.boundAddress!] : const [],
          );
      unawaited(callController.handleIncomingSignal(
        sender: senderPeer,
        rawMessage: messageContent,
      ));
      if (rxJob != null) {
        _activeJobs.remove(rxJob.id);
      }
      _syncWindowsTrayState();
      notifyListeners();
      return;
    }

    if (isText && messageContent != null && messageContent.startsWith(_groupControlPrefix)) {
      try {
        final rawJson = messageContent.substring(_groupControlPrefix.length);
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        await applyIncomingGroupSyncMap(
          decoded,
          senderFingerprint: chatPeerFp,
        );
      } catch (e) {
        debugPrint('[BesideState] Failed to parse group control packet: $e');
      }
      if (rxJob != null) {
        _activeJobs.remove(rxJob.id);
      }
      _syncWindowsTrayState();
      notifyListeners();
      return;
    }

    final groupEnv = isText ? _tryParseGroupMessageEnvelope(messageContent) : null;
    if (groupEnv != null) {
      if (groupEnv.groupMap != null) {
        await applyIncomingGroupSyncMap(
          {'action': 'upsert', 'group': groupEnv.groupMap},
          senderFingerprint: chatPeerFp,
        );
      }
      if (groupEnv.groupId != null && groupEnv.groupId!.isNotEmpty) {
        targetConversationFp = groupEnv.groupId!;
      }
      messageContent = groupEnv.text;
    } else if (!isText && chatPeerFp.isNotEmpty) {
      final route = _pendingIncomingGroupFileRoutes.remove(chatPeerFp);
      if (route != null && DateTime.now().isBefore(route.expiresAt)) {
        targetConversationFp = route.groupId;
      }
    }

    if (isText && messageContent != null && messageContent.isNotEmpty) {
      _cacheReceivedText(tid, messageContent);
      if (_autoCopyReceivedText) {
        try {
          await Clipboard.setData(ClipboardData(text: messageContent));
          HapticFeedback.lightImpact();
        } catch (e) {
          debugPrint('[BesideState] Error copying to clipboard: $e');
        }
      }

      rxJob?.textMessageContent = messageContent;
      rxJob?.status = TransferJobStatus.completed;

      _lastReceivedMessage = ReceivedTextMessage(
        transferId: tid,
        senderName: event.peerDeviceName ?? 'Closr Device',
        senderFingerprint: event.peerFingerprint ?? '',
        content: messageContent,
        timestamp: DateTime.now(),
        isTrusted: event.isTrusted ?? false,
      );
    }

    final isMultiFileBatch =
        (event.isBatch == true) && ((event.batchTotalFiles ?? 1) > 1);
    final resolvedFileTitle = isMultiFileBatch
        ? '${event.batchTotalFiles} files (${event.fileName ?? "Batch"})'
        : (event.fileName ?? rxJob?.title ?? 'File');
    final resolvedTotalBytes = event.fileSize?.toInt() ??
        (rxJob?.id == event.transferId ? rxJob?.totalBytes : null) ??
        0;

    final historyItem = BesideHistoryItem(
      id: BesideId.generate('rx'),
      type: isText ? HistoryType.text : HistoryType.file,
      isOutgoing: false,
      peerName: event.peerDeviceName ?? 'Closr Device',
      peerFingerprint: event.peerFingerprint ?? '',
      title: isText
          ? ((messageContent != null && messageContent.isNotEmpty)
              ? (messageContent.length > 50
                  ? '${messageContent.substring(0, 50)}...'
                  : messageContent)
              : 'Text Message')
          : resolvedFileTitle,
      content: messageContent,
      filePath: savedPath,
      isFolder: isMultiFileBatch || (savedPath != null && Directory(savedPath).existsSync()),
      totalBytes: resolvedTotalBytes,
      isSuccess: true,
      timestamp: DateTime.now(),
    );
    await addHistoryItem(historyItem);

    if (targetConversationFp.isNotEmpty) {
      final list = _chatMessages[targetConversationFp] ?? [];
      final existingIdx = list.indexWhere((m) =>
          (event.transferId != null && m.transferId == event.transferId) ||
          (event.transferId != null && m.id == event.transferId) ||
          m.id == tid);
      if (isText) {
        if (existingIdx != -1) {
          updateChatMessage(targetConversationFp, list[existingIdx].id, (m) {
            m.status = ChatMessageStatus.delivered;
            m.text = messageContent;
            m.fileSize = utf8.encode(messageContent ?? '').length;
            m.progress = 1.0;
          });
        } else {
          addChatMessage(ChatMessage(
            id: tid,
            conversationFingerprint: targetConversationFp,
            senderFingerprint: chatPeerFp,
            senderName: event.peerDeviceName ?? 'Closr Device',
            isOutgoing: false,
            timestamp: DateTime.now(),
            type: ChatMessageType.text,
            text: messageContent,
            fileSize: utf8.encode(messageContent ?? '').length,
            status: ChatMessageStatus.delivered,
            transferId: tid,
          ));
        }
      } else {
        final isAllImg = resolvedFileTitle.toLowerCase().endsWith('.jpg') ||
            resolvedFileTitle.toLowerCase().endsWith('.png') ||
            resolvedFileTitle.toLowerCase().endsWith('.jpeg') ||
            resolvedFileTitle.toLowerCase().endsWith('.webp') ||
            resolvedFileTitle.toLowerCase().endsWith('.gif');
        final isFolder = (event.isBatch == true) &&
            ((event.batchTotalFiles ?? 1) > 1) &&
            !isAllImg &&
            !resolvedFileTitle.contains('.');
        final chatType = isAllImg
            ? ChatMessageType.photo
            : (isFolder ? ChatMessageType.folder : ChatMessageType.file);

        if (existingIdx != -1) {
          updateChatMessage(targetConversationFp, list[existingIdx].id, (m) {
            m.status = ChatMessageStatus.saved;
            m.fileName = resolvedFileTitle;
            m.filePath = savedPath;
            m.fileSize = resolvedTotalBytes;
            m.progress = 1.0;
            m.isFolder = isFolder;
            m.fileCount = event.batchTotalFiles ?? 1;
          });
        } else {
          addChatMessage(ChatMessage(
            id: tid,
            conversationFingerprint: targetConversationFp,
            senderFingerprint: chatPeerFp,
            senderName: event.peerDeviceName ?? 'Closr Device',
            isOutgoing: false,
            timestamp: DateTime.now(),
            type: chatType,
            fileName: resolvedFileTitle,
            filePath: savedPath,
            fileSize: resolvedTotalBytes,
            isFolder: isFolder,
            fileCount: event.batchTotalFiles ?? 1,
            status: ChatMessageStatus.saved,
            transferId: tid,
          ));
        }
      }
    }

    final notificationTargetPath = isMultiFileBatch
        ? (_saveDirectory ?? savedPath)
        : savedPath;
    await PlatformService.showCompletionNotification(
      title: isText
          ? 'Message from ${event.peerDeviceName ?? "Paired Device"}'
          : 'Received from ${event.peerDeviceName ?? "Paired Device"}',
      message: formatCompletionToastBody(
        event: event,
        isText: isText,
        messageContent: messageContent,
      ),
      savedPath: notificationTargetPath,
      transferId: tid,
      isText: isText,
      textContent: messageContent,
      isDirectory: isMultiFileBatch,
    );
    _syncWindowsTrayState();
    _scheduleActiveJobAutoDismiss(autoDismissDelay, tid);
    notifyListeners();
  }

  Future<void> stopListener() async {
    try {
      final sub = _listenerSub;
      _listenerSub = null;
      try {
        await rust_api.stopAppListener();
      } catch (e) {
        debugPrint('Error calling stopAppListener: $e');
      }
      if (sub != null) {
        await sub.cancel().timeout(const Duration(milliseconds: 300), onTimeout: () {});
      }
      _isListening = false;
      _boundAddress = null;
      _listenerPort = null;
      _syncWindowsTrayState();
      notifyListeners();
    } catch (e) {
      debugPrint('Error stopping listener: $e');
    }
  }

  bool _isPairingOpen = false;
  bool get isPairingOpen => _isPairingOpen;

  Future<void> openPairing({int durationSecs = 60}) async {
    try {
      await rust_api.openPairingWindow(durationSecs: BigInt.from(durationSecs));
      _isPairingOpen = true;
      notifyListeners();
    } catch (e) {
      debugPrint('Error opening pairing window: $e');
      _isPairingOpen = durationSecs > 0;
      notifyListeners();
    }
  }

  Future<void> closePairing() async {
    try {
      await rust_api.openPairingWindow(durationSecs: BigInt.zero);
      _isPairingOpen = false;
      notifyListeners();
    } catch (e) {
      debugPrint('Error closing pairing window: $e');
      _isPairingOpen = false;
      notifyListeners();
    }
  }

  Future<void> confirmIncomingPairing(String sessionId, bool confirmed, {bool isIdentityReplacementDecline = false}) async {
    final pairingPeerFp = _activeIncomingPairing?.peerFingerprint;
    _activeIncomingPairing = null;
    if (confirmed) {
      _isPairingOpen = false;
    }
    if (!confirmed && pairingPeerFp != null && !isIdentityReplacementDecline) {
      recordPeerDeclined(pairingPeerFp);
    } else if (confirmed && pairingPeerFp != null) {
      clearPeerCooldown(pairingPeerFp);
    }
    try {
      await rust_api.respondToPairing(sessionId: sessionId, confirmed: confirmed);
    } catch (e) {
      debugPrint('Error responding to pairing: $e');
    } finally {
      notifyListeners();
    }
  }

  Future<void> confirmIncomingTransfer(String transferId, bool accept) async {
    final targetEvent = _removePendingIncomingTransfer(transferId);
    final peerFp = targetEvent?.peerFingerprint;
    if (!accept) {
      if (peerFp != null) {
        recordPeerDeclined(peerFp);
        updateChatMessage(peerFp, transferId, (m) {
          m.status = ChatMessageStatus.declined;
          m.errorMessage = 'Transfer declined';
        });
      }
      _recordReceiveOutcome(
        transferId,
        const ReceiveOutcome(
          status: TransferJobStatus.declined,
          message: 'Transfer declined',
        ),
      );
    } else if (peerFp != null) {
      clearPeerCooldown(peerFp);
      updateChatMessage(peerFp, transferId, (m) {
        m.status = ChatMessageStatus.transferring;
      });
    }
    try {
      if (accept) {
        final isBatch = targetEvent?.isBatch ?? false;
        final totalFiles = targetEvent?.batchTotalFiles ?? 1;
        final isText = (targetEvent?.fileName == 'Direct Message') ||
            (targetEvent?.fileName?.contains('beside_text_') ?? false) ||
            (targetEvent?.filesPreview?.any((p) => p.contains('beside_text_')) ?? false);
        final dispTitle = isText
            ? 'Direct Message'
            : (isBatch ? 'Batch ($totalFiles files)' : (targetEvent?.fileName ?? 'File'));
        final totalBytes = targetEvent?.fileSize?.toInt() ?? 0;
        final rxJob = ActiveTransferJob(
          id: transferId,
          direction: TransferDirection.receiving,
          peerName: targetEvent?.peerDeviceName ?? 'Closr Device',
          peerFingerprint: targetEvent?.peerFingerprint ?? '',
          title: dispTitle,
          isBatch: isBatch,
          totalFiles: totalFiles,
          totalBytes: totalBytes,
          isTextMessage: isText,
          status: TransferJobStatus.transferring,
          message: isText ? 'Receiving message...' : 'Receiving $dispTitle...',
        );
        _setActiveJob(transferId, rxJob);
      }
      try {
        await rust_api.respondToTransfer(transferId: transferId, accept: accept);
      } catch (e) {
        debugPrint('Error calling rust_api.respondToTransfer: $e');
      }
    } catch (e) {
      debugPrint('Error responding to transfer: $e');
    } finally {
      _syncWindowsTrayState();
      notifyListeners();
    }
  }

  Future<void> sendTextMessage({
    required String peerAddr,
    required rust_api.DiscoveredPeerCard peer,
    required String text,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final item = rust_api.AppBatchSendItem(
      localPath: trimmed,
      relpath: '__beside_native_text__',
    );
    final totalBytes = utf8.encode(trimmed).length;

    startSendJob(
      peerAddr: peerAddr,
      peer: peer,
      items: [item],
      totalBytes: totalBytes,
      isTextMessage: true,
      textMessageContent: trimmed,
    );
  }

  void startSendJob({
    required String peerAddr,
    required rust_api.DiscoveredPeerCard peer,
    required List<rust_api.AppBatchSendItem> items,
    required int totalBytes,
    bool isTextMessage = false,
    String? textMessageContent,
    String? shareStagingDir,
    void Function(rust_api.BatchProgressEvent event)? onProgress,
    Stream<rust_api.BatchProgressEvent>? testStreamOverride,
  }) {
    final initialTransferId = BesideId.generate('tx');
    var activeTransferId = initialTransferId;
    final title = isTextMessage
        ? ((textMessageContent != null && textMessageContent.isNotEmpty)
            ? (textMessageContent.length > 40
                ? '${textMessageContent.substring(0, 40)}...'
                : textMessageContent)
            : 'Text Message')
        : (items.length > 1
            ? 'Batch (${items.length} files)'
            : (items.isNotEmpty ? items.first.relpath : 'Files'));

    final newJob = ActiveTransferJob(
      id: initialTransferId,
      direction: TransferDirection.sending,
      peerName: peer.deviceName,
      peerFingerprint: peer.fingerprint,
      peerAddr: peerAddr,
      peerCard: peer,
      title: title,
      isBatch: items.length > 1,
      totalFiles: items.length,
      currentFileIndex: 1,
      currentFileName: items.isNotEmpty ? items.first.relpath : '',
      bytesTransferred: 0,
      totalBytes: totalBytes,
      status: TransferJobStatus.connecting,
      message: 'Connecting to ${peer.deviceName}...',
      isTextMessage: isTextMessage,
      textMessageContent: textMessageContent,
      batchItems: List.of(items),
    );
    _setActiveJob(initialTransferId, newJob);

    notifyListeners();

    if (_configDir == null && testStreamOverride == null) return;

    try {
      final stream = testStreamOverride ??
          rust_api.sendBatchToPeer(
            configDir: _configDir!,
            peerAddr: peerAddr,
            peerFingerprint: peer.fingerprint,
            items: items,
          );

      _sendSubs[initialTransferId]?.cancel();
      _sendSubs[initialTransferId] = stream.listen(
        (event) {
          try {
            onProgress?.call(event);
          } catch (_) {}
          var currentJob = (event.transferId != null && event.transferId!.isNotEmpty
                  ? _activeJobs[event.transferId!]
                  : null) ??
              _activeJobs[activeTransferId] ??
              _activeJobs[initialTransferId] ??
              (activeJob?.id == activeTransferId || activeJob?.id == initialTransferId
                  ? activeJob
                  : null);
          if (currentJob == null) return;

          if (event.transferId != null && event.transferId!.isNotEmpty && event.transferId != currentJob.id) {
            final oldId = currentJob.id;
            final newId = event.transferId!;
            final updatedJob = ActiveTransferJob(
              id: newId,
              sessionId: currentJob.sessionId,
              direction: currentJob.direction,
              peerName: currentJob.peerName,
              peerFingerprint: currentJob.peerFingerprint,
              peerAddr: currentJob.peerAddr,
              peerCard: currentJob.peerCard,
              title: currentJob.title,
              isBatch: currentJob.isBatch,
              totalFiles: currentJob.totalFiles,
              currentFileIndex: currentJob.currentFileIndex,
              currentFileName: currentJob.currentFileName,
              bytesTransferred: currentJob.bytesTransferred,
              totalBytes: currentJob.totalBytes,
              speedMbps: currentJob.speedMbps,
              status: currentJob.status,
              message: currentJob.message,
              error: currentJob.error,
              isTextMessage: currentJob.isTextMessage,
              textMessageContent: currentJob.textMessageContent,
              startTime: currentJob.startTime,
              batchItems: currentJob.batchItems,
              snapshottedItems: currentJob.snapshottedItems,
              failedFiles: currentJob.failedFiles,
              modifiedFilesWarning: currentJob.modifiedFilesWarning,
            );
            _activeJobs.remove(oldId);
            final existingSub = _sendSubs.remove(oldId);
            if (existingSub != null) {
              _sendSubs[newId] = existingSub;
            }
            activeTransferId = newId;
            _setActiveJob(newId, updatedJob);
            currentJob = updatedJob;
          }

          switch (event.eventType) {
            case rust_api.BatchProgressEventType.connecting:
              currentJob.status = TransferJobStatus.connecting;
              currentJob.message = 'Connecting to ${currentJob.peerName}...';
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.waitingForApproval:
              currentJob.status = TransferJobStatus.waitingApproval;
              currentJob.message = 'Waiting for recipient to approve...';
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.transferring:
              currentJob.status = TransferJobStatus.transferring;
              currentJob.bytesTransferred =
                  event.batchBytesTransferred?.toInt() ?? currentJob.bytesTransferred;
              currentJob.totalBytes =
                  event.batchTotalBytes?.toInt() ?? currentJob.totalBytes;
              currentJob.speedMbps = event.speedMbps ?? 0.0;
              if (event.currentFileName != null && event.currentFileName!.isNotEmpty) {
                currentJob.currentFileName = event.currentFileName!;
              }
              if (event.fileIndex != null) {
                currentJob.currentFileIndex = event.fileIndex!;
              }
              currentJob.message =
                  'Sending ${currentJob.currentFileName.isNotEmpty ? currentJob.currentFileName : currentJob.title}';

              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.fileCompleted:
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.sluggishStream:
              currentJob.message = '⚠️ Low throughput detected';
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.success:
              currentJob.status = TransferJobStatus.completed;
              currentJob.bytesTransferred = currentJob.totalBytes;
              currentJob.message = event.message ?? 'Transfer completed successfully!';

              final isMsg = currentJob.isTextMessage;
              final msg = currentJob.textMessageContent;
              final resolvedFilePath = isMsg ? null : (items.isNotEmpty ? items.first.localPath : null);
              addHistoryItem(BesideHistoryItem(
                id: BesideId.generate('tx'),
                type: isMsg ? HistoryType.text : HistoryType.file,
                isOutgoing: true,
                peerName: currentJob.peerName,
                peerFingerprint: currentJob.peerFingerprint,
                title: isMsg
                    ? ((msg != null && msg.isNotEmpty)
                        ? (msg.length > 45 ? '${msg.substring(0, 45)}...' : msg)
                        : 'Text Message')
                    : currentJob.title,
                content: msg,
                filePath: resolvedFilePath,
                isFolder: currentJob.isBatch,
                totalBytes: currentJob.totalBytes,
                isSuccess: true,
                timestamp: DateTime.now(),
              ));

              final chatFp = _normalizeFp(currentJob.peerFingerprint);
              if (chatFp.isNotEmpty) {
                final list = _chatMessages[chatFp] ?? [];
                final alreadyExists = onProgress != null ||
                    list.any((m) =>
                        m.isOutgoing &&
                        (m.transferId == currentJob!.id ||
                            m.transferId == initialTransferId));
                if (!alreadyExists) {
                  if (isMsg) {
                    addChatMessage(ChatMessage(
                      id: BesideId.generate('tx'),
                      conversationFingerprint: chatFp,
                      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                      isOutgoing: true,
                      timestamp: DateTime.now(),
                      type: ChatMessageType.text,
                      text: msg,
                      fileSize: currentJob.totalBytes,
                      status: ChatMessageStatus.delivered,
                      transferId: currentJob.id,
                    ));
                  } else {
                    final isAllImg = currentJob.title.toLowerCase().endsWith('.jpg') ||
                        currentJob.title.toLowerCase().endsWith('.png') ||
                        currentJob.title.toLowerCase().endsWith('.jpeg') ||
                        currentJob.title.toLowerCase().endsWith('.webp') ||
                        currentJob.title.toLowerCase().endsWith('.gif');
                    final isFolder = currentJob.isBatch &&
                        currentJob.totalFiles > 1 &&
                        !isAllImg &&
                        !currentJob.title.contains('.');
                    final chatType = isAllImg
                        ? ChatMessageType.photo
                        : (isFolder ? ChatMessageType.folder : ChatMessageType.file);
                    addChatMessage(ChatMessage(
                      id: BesideId.generate('tx'),
                      conversationFingerprint: chatFp,
                      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                      isOutgoing: true,
                      timestamp: DateTime.now(),
                      type: chatType,
                      fileName: currentJob.title,
                      filePath: resolvedFilePath,
                      fileSize: currentJob.totalBytes,
                      isFolder: isFolder,
                      fileCount: currentJob.totalFiles,
                      status: ChatMessageStatus.delivered,
                      transferId: currentJob.id,
                    ));
                  }
                }
              }

              if (shareStagingDir != null) {
                PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
              }
              _scheduleActiveJobAutoDismiss(null, currentJob.id);
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.declined:
              currentJob.status = TransferJobStatus.declined;
              currentJob.message = event.message ?? 'Transfer was declined by recipient.';
              final isMsgDeclined = currentJob.isTextMessage;
              final msgDeclined = currentJob.textMessageContent;
              final resolvedFilePathDeclined = isMsgDeclined ? null : (items.isNotEmpty ? items.first.localPath : null);
              addHistoryItem(BesideHistoryItem(
                id: BesideId.generate('tx'),
                type: isMsgDeclined ? HistoryType.text : HistoryType.file,
                isOutgoing: true,
                peerName: currentJob.peerName,
                peerFingerprint: currentJob.peerFingerprint,
                title: isMsgDeclined
                    ? ((msgDeclined != null && msgDeclined.isNotEmpty)
                        ? (msgDeclined.length > 45 ? '${msgDeclined.substring(0, 45)}...' : msgDeclined)
                        : 'Text Message')
                    : currentJob.title,
                content: msgDeclined,
                filePath: resolvedFilePathDeclined,
                isFolder: currentJob.isBatch,
                totalBytes: currentJob.totalBytes,
                isSuccess: false,
                error: event.message ?? 'Transfer declined by recipient',
                timestamp: DateTime.now(),
              ));
              if (shareStagingDir != null) {
                PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
              }
              _scheduleActiveJobAutoDismiss(null, currentJob.id);
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.failed:
              currentJob.status = TransferJobStatus.failed;
              currentJob.error = event.error ?? 'Transfer failed';
              currentJob.message = 'Transfer failed';
              if (event.failedFiles != null && event.failedFiles!.isNotEmpty) {
                currentJob.failedFiles = List.of(event.failedFiles!);
              }
              unawaited(_prunePeerIfUnreachable(peer));

              final isMsg = currentJob.isTextMessage;
              final msg = currentJob.textMessageContent;
              final resolvedFilePath = isMsg ? null : (items.isNotEmpty ? items.first.localPath : null);
              addHistoryItem(BesideHistoryItem(
                id: BesideId.generate('tx'),
                type: isMsg ? HistoryType.text : HistoryType.file,
                isOutgoing: true,
                peerName: currentJob.peerName,
                peerFingerprint: currentJob.peerFingerprint,
                title: isMsg
                    ? ((msg != null && msg.isNotEmpty)
                        ? (msg.length > 45 ? '${msg.substring(0, 45)}...' : msg)
                        : 'Text Message')
                    : currentJob.title,
                content: msg,
                filePath: resolvedFilePath,
                isFolder: currentJob.isBatch,
                totalBytes: currentJob.totalBytes,
                isSuccess: false,
                error: event.error ?? 'Transfer failed',
                timestamp: DateTime.now(),
              ));

              final chatFp = _normalizeFp(currentJob.peerFingerprint);
              if (chatFp.isNotEmpty) {
                final list = _chatMessages[chatFp] ?? [];
                final alreadyExists = onProgress != null ||
                    list.any((m) =>
                        m.isOutgoing &&
                        (m.transferId == currentJob!.id ||
                            m.transferId == initialTransferId));
                if (!alreadyExists) {
                  if (isMsg) {
                    addChatMessage(ChatMessage(
                      id: BesideId.generate('tx'),
                      conversationFingerprint: chatFp,
                      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                      isOutgoing: true,
                      timestamp: DateTime.now(),
                      type: ChatMessageType.text,
                      text: msg,
                      fileSize: currentJob.totalBytes,
                      status: ChatMessageStatus.failed,
                      errorMessage: event.error ?? 'Transfer failed',
                      transferId: currentJob.id,
                    ));
                  } else {
                    final isAllImg = currentJob.title.toLowerCase().endsWith('.jpg') ||
                        currentJob.title.toLowerCase().endsWith('.png') ||
                        currentJob.title.toLowerCase().endsWith('.jpeg') ||
                        currentJob.title.toLowerCase().endsWith('.webp') ||
                        currentJob.title.toLowerCase().endsWith('.gif');
                    final isFolder = currentJob.isBatch &&
                        currentJob.totalFiles > 1 &&
                        !isAllImg &&
                        !currentJob.title.contains('.');
                    final chatType = isAllImg
                        ? ChatMessageType.photo
                        : (isFolder ? ChatMessageType.folder : ChatMessageType.file);
                    addChatMessage(ChatMessage(
                      id: BesideId.generate('tx'),
                      conversationFingerprint: chatFp,
                      senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                      senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                      isOutgoing: true,
                      timestamp: DateTime.now(),
                      type: chatType,
                      fileName: currentJob.title,
                      filePath: resolvedFilePath,
                      fileSize: currentJob.totalBytes,
                      isFolder: isFolder,
                      fileCount: currentJob.totalFiles,
                      status: ChatMessageStatus.failed,
                      errorMessage: event.error ?? 'Transfer failed',
                      transferId: currentJob.id,
                    ));
                  }
                }
              }

              if (shareStagingDir != null) {
                PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
              }
              _scheduleActiveJobAutoDismiss(null, currentJob.id);
              notifyListeners();
              break;
            case rust_api.BatchProgressEventType.cancelled:
              _jobAutoDismissTimers[currentJob.id]?.cancel();
              _removeActiveJob(currentJob.id);
              if (shareStagingDir != null) {
                PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
              }
              notifyListeners();
              break;
          }
        },
        onError: (e) {
          try {
            onProgress?.call(rust_api.BatchProgressEvent(
              eventType: rust_api.BatchProgressEventType.failed,
              error: e.toString(),
            ));
          } catch (_) {}
          final jobToFail = _activeJobs[activeTransferId] ??
              _activeJobs[initialTransferId] ??
              (activeJob?.id == activeTransferId || activeJob?.id == initialTransferId
                  ? activeJob
                  : null);
          if (jobToFail != null) {
            jobToFail.status = TransferJobStatus.failed;
            jobToFail.error = e.toString();
            jobToFail.message = 'Transfer error';
          }
          if (shareStagingDir != null) {
            PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
          }
          _scheduleActiveJobAutoDismiss(null, jobToFail?.id ?? activeTransferId);
          notifyListeners();
        },
      );
    } catch (e) {
      final jobToFail = _activeJobs[activeTransferId] ??
          _activeJobs[initialTransferId] ??
          (activeJob?.id == activeTransferId || activeJob?.id == initialTransferId
              ? activeJob
              : null);
      if (jobToFail != null) {
        jobToFail.status = TransferJobStatus.failed;
        jobToFail.error = e.toString();
      }
      if (shareStagingDir != null) {
        PlatformService.cleanupShareStaging(stagingDir: shareStagingDir);
      }
      _scheduleActiveJobAutoDismiss(null, jobToFail?.id ?? activeTransferId);
      notifyListeners();
    }
  }

  /// Retries a failed or declined send job by looking up the job in [_activeJobs].
  ///
  /// Re-snapshots the batch send items (via [rust_api.resnapshotAppBatchItems] or
  /// pure-Dart [FileStat] fallback) and detects if any files were modified on disk
  /// since the first send attempt. If modified, records the warning on the job
  /// and returns a human-readable warning message to surface in the UI.
  Future<String?> retryFailedSendJob(
    String jobId, {
    Stream<rust_api.BatchProgressEvent>? testStreamOverride,
  }) async {
    final job = _activeJobs[jobId];
    if (job == null || job.direction != TransferDirection.sending) {
      debugPrint('[BesideState] Cannot retry send job $jobId: job not found or not outgoing');
      return null;
    }

    final items = List<rust_api.AppBatchSendItem>.from(job.batchItems);
    if (items.isEmpty) {
      debugPrint('[BesideState] Cannot retry send job $jobId: no items found');
      return null;
    }

    // 1. Check for missing files
    final missing = items.any((i) =>
        !File(i.localPath).existsSync() && !Directory(i.localPath).existsSync());
    if (missing) {
      job.status = TransferJobStatus.failed;
      job.error = 'File was moved or deleted. Please select it again.';
      notifyListeners();
      return 'File was moved or deleted. Please select it again.';
    }

    // 2. Re-snapshot items and detect file modifications
    List<String> modifiedRelpaths = [];
    int recalculatedTotalBytes = 0;

    if (job.snapshottedItems.isNotEmpty) {
      try {
        final resnap = await rust_api.resnapshotAppBatchItems(
          items: job.snapshottedItems,
        );
        job.snapshottedItems = resnap.items;
        modifiedRelpaths = resnap.modifiedRelpaths;
        recalculatedTotalBytes = resnap.items.fold<int>(
          0,
          (sum, it) => sum + it.size.toInt(),
        );
      } catch (e) {
        // Fallback for tests or environments where Rust FFI is uninitialized: pure-Dart FileStat comparison
        debugPrint('[BesideState] Rust resnapshot failed/skipped ($e), using local stat fallback');
        final updatedSnapshots = <rust_api.AppSnapshottedBatchItem>[];
        for (final oldSnap in job.snapshottedItems) {
          final file = File(oldSnap.localPath);
          if (file.existsSync()) {
            final stat = file.statSync();
            final currentSize = stat.size;
            final currentMtime = stat.modified.millisecondsSinceEpoch ~/ 1000;
            if (currentSize != oldSnap.size.toInt() ||
                (oldSnap.mtime != null &&
                    (currentMtime - oldSnap.mtime!.toInt()).abs() > 2)) {
              modifiedRelpaths.add(oldSnap.relpath);
            }
            updatedSnapshots.add(rust_api.AppSnapshottedBatchItem(
              localPath: oldSnap.localPath,
              relpath: oldSnap.relpath,
              size: BigInt.from(currentSize),
              mtime: BigInt.from(currentMtime),
            ));
            recalculatedTotalBytes += currentSize;
          } else {
            updatedSnapshots.add(oldSnap);
            recalculatedTotalBytes += oldSnap.size.toInt();
          }
        }
        job.snapshottedItems = updatedSnapshots;
      }
    } else {
      // If we didn't have a previous snapshot, take one now
      try {
        job.snapshottedItems = await rust_api.snapshotAppBatchItems(items: items);
        recalculatedTotalBytes = job.snapshottedItems.fold<int>(
          0,
          (sum, it) => sum + it.size.toInt(),
        );
      } catch (_) {
        for (final item in items) {
          final file = File(item.localPath);
          if (file.existsSync()) {
            recalculatedTotalBytes += file.lengthSync();
          }
        }
      }
    }

    String? warningMessage;
    if (modifiedRelpaths.isNotEmpty) {
      job.modifiedFilesWarning = List.of(modifiedRelpaths);
      warningMessage =
          'Warning: ${modifiedRelpaths.length} file(s) changed since the first attempt (${modifiedRelpaths.join(', ')}) — sending updated file contents.';
      debugPrint('[BesideState] $warningMessage');
    }

    // 3. Resolve destination address and peer card
    final peerCard = job.peerCard;
    final peerAddr = job.peerAddr ?? (peerCard != null ? resolveBestPeerEndpoint(peerCard) : null);
    if (peerAddr == null || peerAddr.isEmpty) {
      job.status = TransferJobStatus.failed;
      job.error = 'Device is not reachable on this network';
      notifyListeners();
      return 'Device is not reachable on this network';
    }

    // 4. Reset job progress and restart send
    job.status = TransferJobStatus.connecting;
    job.bytesTransferred = 0;
    if (recalculatedTotalBytes > 0) {
      job.totalBytes = recalculatedTotalBytes;
    }
    job.error = null;
    job.failedFiles = const [];
    job.message = warningMessage ?? 'Retrying send to ${job.peerName}...';
    notifyListeners();

    final targetPeer = peerCard ??
        rust_api.DiscoveredPeerCard(
          instanceName: job.peerName,
          deviceName: job.peerName,
          fingerprint: job.peerFingerprint,
          addresses: [peerAddr.split(':').first],
          port: int.tryParse(peerAddr.split(':').last) ?? 0,
          pairingOpen: false,
          isTrusted: true,
          deviceType: 'unknown',
          endpoints: [peerAddr],
        );

    startSendJob(
      peerAddr: peerAddr,
      peer: targetPeer,
      items: items,
      totalBytes: job.totalBytes,
      isTextMessage: job.isTextMessage,
      textMessageContent: job.textMessageContent,
      testStreamOverride: testStreamOverride,
    );

    return warningMessage;
  }

  /// Initiates a multi-peer fan-out send job delivering content concurrently
  /// to [peers], bounded by [maxConcurrent] (default: 4 on Windows, 2 on Android).
  Future<String> startMultiPeerSendJob({
    required List<rust_api.DiscoveredPeerCard> peers,
    required List<rust_api.AppBatchSendItem> items,
    required int totalBytes,
    bool isTextMessage = false,
    String? textMessageContent,
    String? shareStagingDir,
    int? maxConcurrent,
    bool suppressIndividualChatLog = false,
    Stream<rust_api.AppMultiPeerProgressEvent>? testStreamOverride,
  }) async {
    final sessionId = BesideId.generate('mpsess');
    if (shareStagingDir != null && shareStagingDir.isNotEmpty) {
      _sessionStagingDirs[sessionId] = shareStagingDir;
    }
    final title = isTextMessage
        ? ((textMessageContent != null && textMessageContent.isNotEmpty)
            ? (textMessageContent.length > 40
                ? '${textMessageContent.substring(0, 40)}...'
                : textMessageContent)
            : 'Text Message')
        : (items.length > 1
            ? 'Batch (${items.length} files)'
            : (items.isNotEmpty ? items.first.relpath : 'Files'));

    // 1. Initial snapshot of items
    List<rust_api.AppSnapshottedBatchItem> snapshotted = [];
    int initialTotalBytes = totalBytes;
    try {
      snapshotted = await rust_api.snapshotAppBatchItems(items: items);
      final snappedTotal = snapshotted.fold<int>(0, (sum, it) => sum + it.size.toInt());
      if (snappedTotal > 0) initialTotalBytes = snappedTotal;
    } catch (e) {
      debugPrint('[BesideState] Snapshot via rust_api failed/skipped ($e), snapshotting locally');
      for (final item in items) {
        final f = File(item.localPath);
        if (f.existsSync()) {
          final stat = f.statSync();
          snapshotted.add(rust_api.AppSnapshottedBatchItem(
            localPath: item.localPath,
            relpath: item.relpath,
            size: BigInt.from(stat.size),
            mtime: BigInt.from(stat.modified.millisecondsSinceEpoch ~/ 1000),
          ));
        }
      }
    }

    // 2. Enqueue an ActiveTransferJob per recipient in _activeJobs (status: queued)
    final Map<String, String> fpToJobId = {};
    for (final peer in peers) {
      final transferId = BesideId.generate('tx');
      final peerAddr = resolveBestPeerEndpoint(peer) ?? '';
      fpToJobId[peer.fingerprint] = transferId;

      final job = ActiveTransferJob(
        id: transferId,
        sessionId: sessionId,
        direction: TransferDirection.sending,
        peerName: peer.deviceName,
        peerFingerprint: peer.fingerprint,
        peerAddr: peerAddr,
        peerCard: peer,
        title: title,
        isBatch: items.length > 1,
        totalFiles: items.length,
        currentFileIndex: 1,
        currentFileName: items.isNotEmpty ? items.first.relpath : '',
        bytesTransferred: 0,
        totalBytes: initialTotalBytes,
        status: TransferJobStatus.queued,
        message: 'Queued to send to ${peer.deviceName}...',
        isTextMessage: isTextMessage,
        textMessageContent: textMessageContent,
        batchItems: List.of(items),
        snapshottedItems: List.of(snapshotted),
      );
      _setActiveJob(transferId, job);
    }
    notifyListeners();

    if (_configDir == null && testStreamOverride == null) return sessionId;

    // 3. Resolve concurrency cap
    final effCap = maxConcurrent ??
        (Platform.isAndroid
            ? BesideConstants.defaultMaxConcurrentPeerTransfersAndroid
            : BesideConstants.defaultMaxConcurrentPeerTransfersWindows);

    // 4. Build rust targets
    final targets = peers.map((p) {
      final addr = resolveBestPeerEndpoint(p) ?? '';
      final tid = fpToJobId[p.fingerprint] ?? BesideId.generate('tx');
      return rust_api.AppMultiPeerTarget(
        transferId: tid,
        peerAddr: addr,
        peerFingerprint: p.fingerprint,
        peerName: p.deviceName,
      );
    }).toList();

    try {
      final stream = testStreamOverride ??
          rust_api.sendBatchToMultiplePeers(
            configDir: _configDir!,
            targets: targets,
            items: items,
            maxConcurrent: effCap,
          );

      _sendSubs[sessionId]?.cancel();
      _sendSubs[sessionId] = stream.listen(
        (event) {
          final targetJobId = (event.transferId.isNotEmpty && _activeJobs.containsKey(event.transferId))
              ? event.transferId
              : (fpToJobId[event.peerFingerprint] ?? '');
          final job = _activeJobs[targetJobId];
          if (job == null && event.eventType != rust_api.AppMultiPeerEventType.sessionCompleted) {
            return;
          }

          switch (event.eventType) {
            case rust_api.AppMultiPeerEventType.queued:
              if (job != null) {
                job.status = TransferJobStatus.queued;
                job.message = 'Queued...';
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.connecting:
              if (job != null) {
                job.status = TransferJobStatus.connecting;
                job.message = 'Connecting to ${job.peerName}...';
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.waitingForApproval:
              if (job != null) {
                job.status = TransferJobStatus.waitingApproval;
                job.message = 'Waiting for recipient to approve...';
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.transferring:
              if (job != null) {
                job.status = TransferJobStatus.transferring;
                job.bytesTransferred =
                    event.bytesTransferred.toInt();
                job.totalBytes = event.totalBytes.toInt();
                job.speedMbps = event.speedMbps;
                job.message = 'Sending ${job.title}';
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.sluggishStream:
              if (job != null) {
                job.message = '⚠️ Low throughput detected';
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.success:
              if (job != null) {
                job.status = TransferJobStatus.completed;
                job.bytesTransferred = job.totalBytes;
                job.message = event.message ?? 'Delivered successfully!';

                final isMsg = job.isTextMessage;
                final msg = job.textMessageContent;
                final resolvedFilePath = isMsg ? null : (items.isNotEmpty ? items.first.localPath : null);
                if (peers.length == 1) {
                  addHistoryItem(BesideHistoryItem(
                    id: BesideId.generate('tx'),
                    type: isMsg ? HistoryType.text : HistoryType.file,
                    isOutgoing: true,
                    peerName: job.peerName,
                    peerFingerprint: job.peerFingerprint,
                    title: isMsg
                        ? ((msg != null && msg.isNotEmpty)
                            ? (msg.length > 45 ? '${msg.substring(0, 45)}...' : msg)
                            : 'Text Message')
                        : job.title,
                    content: msg,
                    filePath: resolvedFilePath,
                    isFolder: job.isBatch,
                    totalBytes: job.totalBytes,
                    isSuccess: true,
                    timestamp: DateTime.now(),
                  ));
                }

                final chatFp = _normalizeFp(job.peerFingerprint);
                if (!suppressIndividualChatLog && chatFp.isNotEmpty) {
                  final list = _chatMessages[chatFp] ?? [];
                  final alreadyExists = list.any((m) =>
                      m.isOutgoing && m.transferId == job.id);
                  if (!alreadyExists) {
                    if (isMsg) {
                      addChatMessage(ChatMessage(
                        id: BesideId.generate('tx'),
                        conversationFingerprint: chatFp,
                        senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                        senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                        isOutgoing: true,
                        timestamp: DateTime.now(),
                        type: ChatMessageType.text,
                        text: msg,
                        fileSize: job.totalBytes,
                        status: ChatMessageStatus.delivered,
                        transferId: job.id,
                      ));
                    } else {
                      final isAllImg = job.title.toLowerCase().endsWith('.jpg') ||
                          job.title.toLowerCase().endsWith('.png') ||
                          job.title.toLowerCase().endsWith('.jpeg') ||
                          job.title.toLowerCase().endsWith('.webp') ||
                          job.title.toLowerCase().endsWith('.gif');
                      final isFolder = job.isBatch &&
                          job.totalFiles > 1 &&
                          !isAllImg &&
                          !job.title.contains('.');
                      final chatType = isAllImg
                          ? ChatMessageType.photo
                          : (isFolder ? ChatMessageType.folder : ChatMessageType.file);
                      addChatMessage(ChatMessage(
                        id: BesideId.generate('tx'),
                        conversationFingerprint: chatFp,
                        senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                        senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                        isOutgoing: true,
                        timestamp: DateTime.now(),
                        type: chatType,
                        fileName: job.title,
                        filePath: resolvedFilePath,
                        fileSize: job.totalBytes,
                        isFolder: isFolder,
                        fileCount: job.totalFiles,
                        status: ChatMessageStatus.delivered,
                        transferId: job.id,
                      ));
                    }
                  }
                }

                _scheduleActiveJobAutoDismiss(null, job.id);
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.declined:
              if (job != null) {
                job.status = TransferJobStatus.declined;
                job.message = event.message ?? 'Transfer declined by recipient.';
                if (peers.length == 1) {
                  final isMsgDeclined = job.isTextMessage;
                  final msgDeclined = job.textMessageContent;
                  final resolvedFilePathDeclined = isMsgDeclined ? null : (items.isNotEmpty ? items.first.localPath : null);
                  addHistoryItem(BesideHistoryItem(
                    id: BesideId.generate('tx'),
                    type: isMsgDeclined ? HistoryType.text : HistoryType.file,
                    isOutgoing: true,
                    peerName: job.peerName,
                    peerFingerprint: job.peerFingerprint,
                    title: isMsgDeclined
                        ? ((msgDeclined != null && msgDeclined.isNotEmpty)
                            ? (msgDeclined.length > 45 ? '${msgDeclined.substring(0, 45)}...' : msgDeclined)
                            : 'Text Message')
                        : job.title,
                    content: msgDeclined,
                    filePath: resolvedFilePathDeclined,
                    isFolder: job.isBatch,
                    totalBytes: job.totalBytes,
                    isSuccess: false,
                    error: event.message ?? 'Transfer declined by recipient',
                    timestamp: DateTime.now(),
                  ));
                }
                _scheduleActiveJobAutoDismiss(null, job.id);
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.cancelled:
              if (job != null) {
                job.status = TransferJobStatus.cancelled;
                job.error = 'Transfer cancelled';
                _scheduleActiveJobAutoDismiss(null, job.id);
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.failed:
              if (job != null) {
                job.status = TransferJobStatus.failed;
                job.error = event.error ?? 'Transfer failed';
                job.message = 'Transfer failed';
                if (event.failedFiles != null && event.failedFiles!.isNotEmpty) {
                  job.failedFiles = List.of(event.failedFiles!);
                }
                final isMsg = job.isTextMessage;
                final msg = job.textMessageContent;
                final resolvedFilePath = isMsg ? null : (items.isNotEmpty ? items.first.localPath : null);
                if (peers.length == 1) {
                  addHistoryItem(BesideHistoryItem(
                    id: BesideId.generate('tx'),
                    type: isMsg ? HistoryType.text : HistoryType.file,
                    isOutgoing: true,
                    peerName: job.peerName,
                    peerFingerprint: job.peerFingerprint,
                    title: isMsg
                        ? ((msg != null && msg.isNotEmpty)
                            ? (msg.length > 45 ? '${msg.substring(0, 45)}...' : msg)
                            : 'Text Message')
                        : job.title,
                    content: msg,
                    filePath: resolvedFilePath,
                    isFolder: job.isBatch,
                    totalBytes: job.totalBytes,
                    isSuccess: false,
                    error: event.error ?? 'Transfer failed',
                    timestamp: DateTime.now(),
                  ));
                }

                final chatFp = _normalizeFp(job.peerFingerprint);
                if (!suppressIndividualChatLog && chatFp.isNotEmpty) {
                  final list = _chatMessages[chatFp] ?? [];
                  final alreadyExists = list.any((m) =>
                      m.isOutgoing && m.transferId == job.id);
                  if (!alreadyExists) {
                    if (isMsg) {
                      addChatMessage(ChatMessage(
                        id: BesideId.generate('tx'),
                        conversationFingerprint: chatFp,
                        senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                        senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                        isOutgoing: true,
                        timestamp: DateTime.now(),
                        type: ChatMessageType.text,
                        text: msg,
                        fileSize: job.totalBytes,
                        status: ChatMessageStatus.failed,
                        errorMessage: event.error ?? 'Transfer failed',
                        transferId: job.id,
                      ));
                    } else {
                      final isAllImg = job.title.toLowerCase().endsWith('.jpg') ||
                          job.title.toLowerCase().endsWith('.png') ||
                          job.title.toLowerCase().endsWith('.jpeg') ||
                          job.title.toLowerCase().endsWith('.webp') ||
                          job.title.toLowerCase().endsWith('.gif');
                      final isFolder = job.isBatch &&
                          job.totalFiles > 1 &&
                          !isAllImg &&
                          !job.title.contains('.');
                      final chatType = isAllImg
                          ? ChatMessageType.photo
                          : (isFolder ? ChatMessageType.folder : ChatMessageType.file);
                      addChatMessage(ChatMessage(
                        id: BesideId.generate('tx'),
                        conversationFingerprint: chatFp,
                        senderFingerprint: _normalizeFp(_deviceInfo?.fingerprint ?? ''),
                        senderName: _deviceInfo?.deviceName ?? 'Closr Device',
                        isOutgoing: true,
                        timestamp: DateTime.now(),
                        type: chatType,
                        fileName: job.title,
                        filePath: resolvedFilePath,
                        fileSize: job.totalBytes,
                        isFolder: isFolder,
                        fileCount: job.totalFiles,
                        status: ChatMessageStatus.failed,
                        errorMessage: event.error ?? 'Transfer failed',
                        transferId: job.id,
                      ));
                    }
                  }
                }
                _scheduleActiveJobAutoDismiss(null, job.id);
                notifyListeners();
              }
              break;
            case rust_api.AppMultiPeerEventType.sessionCompleted:
              final sessionJobs = _activeJobs.values.where((j) => j.sessionId == sessionId).toList();
              if (sessionJobs.isNotEmpty) {
                _recentSessionJobs[sessionId] = List.of(sessionJobs);
                _lastCompletedSessionJobs = List.of(sessionJobs);
              }
              if (peers.length > 1) {
                final delivered = sessionJobs.where((j) => j.status == TransferJobStatus.completed).length;
                final failed = sessionJobs.where((j) =>
                    j.status == TransferJobStatus.failed ||
                    j.status == TransferJobStatus.declined ||
                    j.status == TransferJobStatus.cancelled).length;
                final recNames = sessionJobs.map((j) => j.peerName).toList();
                final summaryTitle = sessionJobs.isNotEmpty ? sessionJobs.first.title : 'Files';
                final isFolder = sessionJobs.any((j) => j.isBatch);
                final fileList = sessionJobs.isNotEmpty ? sessionJobs.first.batchItems.map((b) => b.relpath).toList() : <String>[];
                final totalBytes = sessionJobs.isNotEmpty ? sessionJobs.first.totalBytes : 0;

                addHistoryItem(BesideHistoryItem(
                  id: BesideId.generate('tx'),
                  type: HistoryType.file,
                  isOutgoing: true,
                  peerName: recNames.join(', '),
                  peerFingerprint: sessionJobs.map((j) => j.peerFingerprint).join(','),
                  title: '$summaryTitle ($delivered/${sessionJobs.length} delivered)',
                  totalBytes: totalBytes,
                  isFolder: isFolder,
                  fileList: fileList,
                  isSuccess: delivered > 0,
                  timestamp: DateTime.now(),
                  sessionId: sessionId,
                  recipientNames: recNames,
                  deliveredCount: delivered,
                  failedCount: failed,
                ));
              }
              _scheduleSessionAutoDismiss(sessionId, const Duration(seconds: 15));
              notifyListeners();
              break;
          }
        },
        onError: (e) {
          debugPrint('[BesideState] Multi-peer fan-out error for session $sessionId: $e');
          for (final tid in fpToJobId.values) {
            final j = _activeJobs[tid];
            if (j != null && j.isActive) {
              j.status = TransferJobStatus.failed;
              j.error = e.toString();
              j.message = 'Transfer failed';
              _scheduleActiveJobAutoDismiss(null, tid);
            }
          }
          notifyListeners();
        },
      );
    } catch (e) {
      debugPrint('[BesideState] Exception launching multi-peer fan-out: $e');
      for (final tid in fpToJobId.values) {
        final j = _activeJobs[tid];
        if (j != null && j.isActive) {
          j.status = TransferJobStatus.failed;
          j.error = e.toString();
          _scheduleActiveJobAutoDismiss(null, tid);
        }
      }
      notifyListeners();
    }

    return sessionId;
  }

  Future<void> cancelActiveTransfer(String transferId) async {
    try {
      final resolvedTransferId = _msgIdToTransferId[transferId] ??
          (_activeJobs.containsKey(transferId) ? transferId : null) ??
          (activeJob != null && activeJob!.id.isNotEmpty ? activeJob!.id : null) ??
          transferId;

      // 1. Immediately update UI state for all matching chat messages
      _chatMessages.forEach((fp, list) {
        for (final m in list) {
          if (m.transferId == resolvedTransferId ||
              m.transferId == transferId ||
              m.id == transferId ||
              _msgIdToTransferId[m.id] == resolvedTransferId) {
            m.status = ChatMessageStatus.cancelled;
            m.errorMessage = 'Transfer cancelled';
            m.progress = 0.0;
            m.speedMbps = 0.0;
          }
        }
      });

      // 2. Clear active transfer job state
      _jobAutoDismissTimers[resolvedTransferId]?.cancel();
      _jobAutoDismissTimers.remove(resolvedTransferId);
      _sendSubs[resolvedTransferId]?.cancel();
      _sendSubs.remove(resolvedTransferId);

      final currentJob = _activeJobs[resolvedTransferId];
      if (currentJob != null && currentJob.sessionId != null) {
        // Multi-peer transfer job: keep in _activeJobs with status=cancelled so final summary counts it
        currentJob.status = TransferJobStatus.cancelled;
        currentJob.error = 'Transfer cancelled by user';
      } else {
        // Single-peer transfer job: remove immediately as before
        _activeJobs.remove(resolvedTransferId);
      }

      // 3. Immediately notify UI of cancelled state
      notifyListeners();

      // 4. Cancel transfer in Rust core
      try {
        await rust_api.cancelTransfer(transferId: resolvedTransferId);
      } catch (e) {
        debugPrint('[BesideState] Error cancelling transfer with resolved ID $resolvedTransferId: $e');
        if (resolvedTransferId != transferId) {
          try {
            await rust_api.cancelTransfer(transferId: transferId);
          } catch (_) {}
        }
      }

      notifyListeners();
    } catch (e) {
      debugPrint('[BesideState] Error cancelling transfer: $e');
      _sendSubs[transferId]?.cancel();
      _sendSubs.remove(transferId);
      _removeActiveJob(transferId);
      notifyListeners();
    }
  }

  Future<void> setBackgroundVisibility(bool enabled) async {
    if (!isPro && enabled) return;
    _backgroundVisibility = enabled;
    await _saveSettings();
    notifyListeners();
  }

  bool _isBackgrounded = false;
  bool _wasDiscoveringBeforeBackground = false;
  Timer? _discoveryHealthTimer;

  @visibleForTesting
  bool get isDiscoveryHealthTimerActiveForTesting => _discoveryHealthTimer?.isActive ?? false;

  void _startDiscoveryHealthTimer({Duration interval = const Duration(seconds: 5)}) {
    _discoveryHealthTimer?.cancel();
    _discoveryHealthTimer = Timer.periodic(interval, (_) async {
      if (!_initialized) return;

      final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
      if (_isBackgrounded && !isWindows) return;

      // 1. If discovery died unexpectedly while app is open, revive it
      if (!_isDiscovering || _discoverySub == null) {
        if (!_isBackgrounded || isWindows) {
          debugPrint('[BesideState] Discovery health check: recovering inactive discovery');
          await startDiscovery();
        }
      }

      // 2. Periodic network interface check: runs both when listening (to detect stale IP)
      //    and when not listening while receiving is enabled (to recover after Wi-Fi reconnects).
      if (!_isReceivingPaused) {
        await _checkBindingAndMaybeRebind();
      }

      // 3. Prune any manual peers that are no longer reachable over TCP
      if (_manualPeers.isNotEmpty) {
        await _pruneUnreachableManualPeers();
      }

      // 4. Probe offline trusted or previously seen session peers so same-IP reconnects
      //    recover even if the router drops multicast traffic.
      await _probeCachedTrustedPeers();
      await _probeDisconnectedSessionPeers();
    });
  }

  Future<void> onAppBackgrounded() async {
    if (_isBackgrounded) return;
    _isBackgrounded = true;
    _discoveryRecoveryTimer?.cancel();
    _unconfirmedPeerSweepTimer?.cancel();

    // On Windows desktop, hiding the window to the system tray keeps both
    // receiving and LAN peer discovery running in the background.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      // Do not stop listener health check in tray: back off interval to 60s
      _startDiscoveryHealthTimer(interval: const Duration(seconds: 60));
      return;
    }

    _discoveryHealthTimer?.cancel();
    _wasDiscoveringBeforeBackground = _isDiscovering;
    if (_isDiscovering && !_backgroundVisibility) {
      await stopDiscovery();
    }
  }

  Future<void> onAppForegrounded() async {
    if (!_isBackgrounded) return;
    _isBackgrounded = false;
    // Restore normal 5s health check interval in foreground
    _startDiscoveryHealthTimer(interval: const Duration(seconds: 5));
    // Run an immediate listener health check on restore to catch any network changes
    if (!_isReceivingPaused) {
      await _checkBindingAndMaybeRebind(immediateOnStale: true);
    }
    if (_wasDiscoveringBeforeBackground && !_isDiscovering) {
      await startDiscovery();
    }
    if (_isDiscovering) {
      // Re-query network to flush any devices that disconnected while backgrounded
      await refreshDiscovery();
    }
    if (isStoreDistribution) {
      unawaited(syncStoreProStatus(isBackground: true));
    }
  }

  /// Generates a privacy-safe, sanitized diagnostics summary for troubleshooting
  /// discovery, listener, or transfer state.
  ///
  /// Security & Privacy Invariants:
  /// - Never includes file contents, file names, file paths, or chat message text.
  /// - Never includes private keys, license keys/tokens, or full device fingerprints.
  /// - Never includes raw IP addresses or custom device names.
  String buildSanitizedDiagnosticsReport({DateTime? now}) {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final rawFp = _normalizeFp(_deviceInfo?.fingerprint ?? '');
    final fpPrefix = rawFp.length >= 8
        ? rawFp.substring(0, 8)
        : (rawFp.isNotEmpty ? rawFp : 'uninitialized');
    final listenerState = _isListening
        ? 'active (port ${_listenerPort ?? 61734})'
        : (_isReceivingPaused ? 'paused' : 'stopped');
    final hasBoundAddr =
        _boundAddress != null && _boundAddress!.trim().isNotEmpty;

    final buffer = StringBuffer()
      ..writeln('=== Closr Sanitized Diagnostics ===')
      ..writeln('Generated (UTC): $ts')
      ..writeln('Version: ${BesideVersion.displayVersion}')
      ..writeln('Platform: ${defaultTargetPlatform.name}')
      ..writeln('Tier: $licenseTierLabel')
      ..writeln('Initialized: $_initialized')
      ..writeln('Init Error: ${_initError != null ? "present" : "none"}')
      ..writeln('Device Type: $_deviceType')
      ..writeln('Identity Prefix: $fpPrefix')
      ..writeln('Listener State: $listenerState')
      ..writeln('Bound Interface Present: $hasBoundAddr')
      ..writeln('Discovery Active: $_isDiscovering')
      ..writeln('Refreshing Discovery: $_isRefreshing')
      ..writeln('Visible Peers: ${discoveredPeers.length}')
      ..writeln('Trusted Peers: ${_trustedPeers.length}')
      ..writeln('Blocked Peers: ${_blockedPeers.length}')
      ..writeln(
        'Cached Peer Endpoints: ${_peerEndpointCache.length}/${BesideConstants.maxPeerEndpointCacheEntries}',
      )
      ..writeln(
        'Session Seen Peers: ${_sessionSeenFingerprints.length}/${BesideConstants.maxSessionSeenFingerprints}',
      )
      ..writeln(
        'History Entries: ${_history.length}/${BesideConstants.maxHistoryItems}',
      )
      ..writeln('Active Conversations: ${_chatMessages.length}')
      ..writeln('Pending Incoming Requests: ${_pendingIncomingTransfers.length}')
      ..writeln('Expired Incoming Requests: ${_expiredIncomingTransfers.length}')
      ..writeln(
        'Cached Received Texts: ${_receivedTextByTransferId.length}/${BesideConstants.maxCachedReceivedTexts}',
      )
      ..writeln(
        'Dismissed Dialog IDs: ${_dismissedCompletionDialogIds.length}/${BesideConstants.maxDismissedCompletionDialogIds}',
      )
      ..writeln('Auto-Accept Trusted: ${_autoAcceptTrusted && isPro}')
      ..writeln('Last Update Check: $formattedLastUpdateCheck')
      ..write('====================================');
    return buffer.toString();
  }

  /// Self-healing reliability action that prunes expired caches, clears transient
  /// discovery/cooldown state, and restarts network discovery and listener checks.
  Future<void> resetNetworkStackAndCaches() async {
    _unconfirmedPeerSweepTimer?.cancel();
    _unconfirmedPeerFingerprints.clear();
    _peerDeclineCounts.clear();
    _peerCooldownUntil.clear();
    _expiredIncomingTransfers.clear();
    _consecutiveStaleBindingChecks = 0;
    _rebindDeferredDueToTransfer = false;
    if (_prunePeerEndpointCache()) {
      unawaited(_savePeerEndpoints());
    }
    notifyListeners();
    if (_initialized || _customRebindExecutor != null) {
      await _executeRebindAndDiscoveryRestart();
    }
  }

  @override
  void dispose() {
    _networkMonitor.stop();
    _networkChangeDebounceTimer?.cancel();
    _offlineListenerRecoveryTimer?.cancel();
    _discoveryRecoveryTimer?.cancel();
    _discoveryHealthTimer?.cancel();
    _unconfirmedPeerSweepTimer?.cancel();
    for (final timer in _jobAutoDismissTimers.values) {
      timer.cancel();
    }
    _jobAutoDismissTimers.clear();
    for (final sub in _sendSubs.values) {
      sub.cancel();
    }
    _sendSubs.clear();
    _postRebindRefreshTimer?.cancel();
    _licenseSyncTimer?.cancel();
    if (isStoreDistribution) {
      StoreLicenseService.setLicenseChangedListener(null);
    }
    for (final timer in _pendingTransferTimers.values) {
      timer.cancel();
    }
    _pendingTransferTimers.clear();
    _discoverySub?.cancel();
    _listenerSub?.cancel();
    themeModeNotifier.dispose();
    super.dispose();
  }
}
