import 'version.dart';

/// Centralized configuration constants for the Beside Flutter application.
/// Derived from code specifications, protocol invariants, and release metadata.
class BesideConstants {
  BesideConstants._();

  // ---------------------------------------------------------------------------
  // Free Tier Invariants
  // ---------------------------------------------------------------------------
  /// Maximum file size for free-tier transfers: 1 MB (1,048,576 bytes).
  static const int freeMaxFileSizeBytes = 1048576;

  /// Maximum number of files per transfer on free tier: 1.
  static const int freeMaxFilesPerTransfer = 1;

  /// Maximum text length in characters for free-tier quick messages: 40 characters.
  static const int freeMaxTextChars = 40;

  /// Maximum paired devices in TrustStore for free-tier users: 1.
  static const int freeMaxTrustedDevices = 1;

  // ---------------------------------------------------------------------------
  // Protocol & Safety Bounds
  // ---------------------------------------------------------------------------
  /// Maximum length for custom or platform-detected device names: 64 characters.
  static const int maxDeviceNameLength = 64;

  /// Default fallback device name if platform or user name is empty.
  static const String defaultDeviceName = 'Closr Device';

  /// Maximum control message size: 4 MB (accommodates batch manifests up to 10,000 files).
  static const int maxControlMessageSizeBytes = 4 * 1024 * 1024;

  /// Maximum files in a single batch manifest: 10,000.
  static const int maxManifestEntries = 10000;

  /// Maximum text payload size: 1 MB (1,048,576 bytes).
  static const int maxTextSizeBytes = 1048576;

  /// Maximum sanitized preview characters shown in notifications and dialogs: 200.
  static const int maxTextPreviewChars = 200;

  /// Default chunk size for file streaming: 64 KB (65,536 bytes).
  static const int defaultChunkSizeBytes = 65536;

  /// Minimum free disk headroom required before accepting an incoming transfer: 10 MB.
  static const int minDiskSpaceHeadroomBytes = 10 * 1024 * 1024;

  /// Maximum persisted history entries to retain before pruning oldest items.
  static const int maxHistoryItems = 500;

  /// Maximum persisted chat messages per peer conversation before pruning oldest messages.
  static const int maxChatMessagesPerPeer = 500;

  /// Number of consecutive declined incoming requests from a peer before triggering cooldown.
  static const int maxDeclinesBeforeCooldown = 2;

  /// Duration to quietly ignore incoming requests from a peer after repeated declines.
  static const Duration incomingDeclineCooldown = Duration(minutes: 5);

  /// Maximum peer endpoint cache entries retained in `peer_endpoints.json` and RAM.
  static const int maxPeerEndpointCacheEntries = 100;

  /// Time-to-live (TTL) for untrusted peer endpoint cache entries: 30 days.
  static const Duration peerEndpointCacheTtl = Duration(days: 30);

  /// Maximum in-memory cached received text messages for toast clipboard copy actions.
  static const int maxCachedReceivedTexts = 50;

  /// Maximum in-memory dismissed completion dialog transfer IDs retained per session.
  static const int maxDismissedCompletionDialogIds = 100;

  /// Maximum in-memory session-seen peer fingerprints retained for reconnect probing.
  static const int maxSessionSeenFingerprints = 100;

  // ---------------------------------------------------------------------------
  // Timeouts & Delays
  // ---------------------------------------------------------------------------
  /// Incoming transfer request approval timeout: 60 seconds.
  static const Duration approvalTimeout = Duration(seconds: 60);

  /// Pairing confirmation SAS window timeout: 60 seconds.
  static const Duration pairingWindowTimeout = Duration(seconds: 60);

  /// Outbound TLS handshake timeout: 10 seconds.
  static const Duration handshakeTimeout = Duration(seconds: 10);

  /// Network connection timeout: 10 seconds.
  static const Duration networkConnectTimeout = Duration(seconds: 10);

  /// HTTP timeout for license activation calls: 12 seconds.
  static const Duration licenseActivationTimeout = Duration(seconds: 12);

  /// HTTP timeout for GitHub Releases update checks: 10 seconds.
  static const Duration updateCheckTimeout = Duration(seconds: 10);

  /// Periodic background interval between automatic update checks: 24 hours.
  static const Duration updatePeriodicInterval = Duration(hours: 24);

  /// Coalescing debounce delay for Windows Explorer context menu & SendTo IPC paths: 220 ms.
  static const Duration quickSendCoalesceDelay = Duration(milliseconds: 220);

  /// Windows tray close-to-tray balloon hint timeout: 5 seconds.
  static const Duration windowsTrayBalloonTimeout = Duration(seconds: 5);

  // ---------------------------------------------------------------------------
  // Concurrency & Transfer Caps
  // ---------------------------------------------------------------------------
  /// Default concurrency cap for fan-out multi-peer transfers on Windows.
  static const int defaultMaxConcurrentPeerTransfersWindows = 4;

  /// Default concurrency cap for fan-out multi-peer transfers on Android.
  static const int defaultMaxConcurrentPeerTransfersAndroid = 2;

  /// Hard cap on maximum concurrent peer transfers allowed in Beside.
  static const int maxConcurrentPeerTransfersHardCap = 8;

  // ---------------------------------------------------------------------------
  // URLs & Services (Centralized; TODO: update with new Tyranox/Closr URLs)
  // ---------------------------------------------------------------------------
  // TODO: update licenseServerUrl / websiteUrl / githubRepoUrl when new Tyranox/Closr URLs are provided.
  static const String defaultLicenseServerUrl = BesideVersion.licenseServerUrl;
  static const String websiteUrl = BesideVersion.websiteUrl;
  static const String devicesPortalUrl = '$websiteUrl/devices';
  static const String privacyPolicyUrl = '$websiteUrl/privacy-store';
  static const String githubOrgUrl = 'https://github.com/$githubOwner';
  static const String githubRepoUrl = BesideVersion.githubRepoUrl;
  static const String githubOwner = BesideVersion.githubOwner;
  static const String githubRepo = BesideVersion.githubRepo;
  static const String checksumsAssetName = BesideVersion.checksumsAssetName;
  static const String gumroadUrl =
      isStoreDistribution ? '' : BesideVersion.gumroadUrl;
  static const String itchUrl =
      isStoreDistribution ? '' : BesideVersion.itchUrl;
  static const String sourceforgeUrl =
      isStoreDistribution ? '' : BesideVersion.sourceforgeUrl;
  static const String supportEmail = 'khthisald@gmail.com';
  static const String proPriceUsd = BesideVersion.proPriceUsd;
  static const int proMaxDevices = BesideVersion.proMaxDevices;

  /// Distribution channel selected at compile time (`direct` or `store`).
  static const String besideDistribution = String.fromEnvironment(
    'CLOSR_DISTRIBUTION',
    defaultValue: 'direct',
  );

  /// True when compiled as the Microsoft Store (MSIX) flavor.
  static const bool isStoreDistribution = besideDistribution == 'store';

  /// True when compiled as the Direct (Inno / portable ZIP) flavor.
  static const bool isDirectDistribution = !isStoreDistribution;

  /// Microsoft Store App ID (12-char Store ID from Partner Center).
  static const String storeAppId = String.fromEnvironment(
    'CLOSR_STORE_APP_ID',
    defaultValue: '',
  );

  /// Microsoft Store review deep link (`ms-windows-store://review/?ProductId=<CLOSR_STORE_APP_ID>`).
  static String get storeReviewUrl => storeAppId.trim().isNotEmpty
      ? 'ms-windows-store://review/?ProductId=${storeAppId.trim()}'
      : 'ms-windows-store://review/';

  /// Microsoft Store durable add-on Product ID for Closr Pro.
  static const String storeProProductId = String.fromEnvironment(
    'CLOSR_STORE_PRO_ID',
    defaultValue: '',
  );

  /// Optional test-only simulation override (`free` or `pro`), passed via
  /// `--dart-define=CLOSR_STORE_SIMULATE=...` in dev/test builds.
  static const String storeSimulateMode = String.fromEnvironment(
    'CLOSR_STORE_SIMULATE',
    defaultValue: '',
  );

  /// Compile-time flags enabling dart AOT tree-shaking of simulation branches
  /// in release/upload builds (`--simulate none`).
  static const bool isStoreSimulateFree = storeSimulateMode == 'free';
  static const bool isStoreSimulatePro = storeSimulateMode == 'pro';
  static const bool isStoreSimulateEnabled =
      isStoreSimulateFree || isStoreSimulatePro;
}
