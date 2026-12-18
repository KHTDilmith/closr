import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:http/http.dart' as http;

import '../version.dart';

/// Windows public support repository for feeds and release assets:
const String kDefaultNewPublicOwner = 'TyranoxHQ';
const String kDefaultNewPublicRepo = 'closr';

/// Primary Worker proxy feed URL template.
const String kWorkerFeedEndpointTemplate =
    'https://beside-license-worker.khthisald.workers.dev/api/v1/releases/{platform}/latest';

/// Secondary GitHub Pages feed URL template.
const String kPagesFeedEndpointTemplate =
    'https://$kDefaultNewPublicOwner.github.io/$kDefaultNewPublicRepo/releases/{platform}/latest.json';

/// Ordered feed endpoint templates list (strictly Worker proxy + GitHub Pages, no api.github.com fallback).
const List<String> kDefaultFeedEndpointTemplates = [
  kWorkerFeedEndpointTemplate,
  kPagesFeedEndpointTemplate,
];

/// Maximum release notes body size (100 KB) before truncation.
const int kMaxReleaseNotesBytes = 100 * 1024;

/// Minimum interval between automatic background update checks (24 hours).
const Duration kAutoUpdateCheckInterval = Duration(hours: 24);

/// Network timeout for update metadata requests (10 seconds).
const Duration kUpdateCheckTimeout = Duration(seconds: 10);

/// Maximum number of HTTP redirects allowed when downloading release assets.
const int kMaxAllowedRedirects = 5;

/// Built-in fallback release notes for the currently installed version when offline.
const String kBuiltInCurrentReleaseNotes = '''
### Beside v${BesideVersion.version}

- **Local-First Peer-to-Peer Sharing**: Direct file, folder, and text transfers over local Wi-Fi with mutual TLS 1.3 and SPKI SHA-256 fingerprint pinning.
- **8-Digit SAS Pairing**: Visual Short Authentication String verification derived from RFC 8446 TLS Exporters.
- **Windows Desktop Integration**: System tray with close-to-tray, Start with Windows (`--minimized`), native Windows toast notifications (`Accept`, `Decline`, `Copy`, `Open`, `Open folder`), and classic File Explorer `"Send with Closr"` context menu.
- **Android Integration**: System Share Sheet target (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`), foreground transfer service, MediaStore gallery indexing, and opt-in background listening.
- **Update Checker & Release Notes Viewer**: Privacy-preserving release update checker with SHA-256 checksum and optional Ed25519 feed signature verification.
''';

/// Signature verifier hook typedef for unit tests and pluggable cryptographic verifiers.
typedef Ed25519VerifierHook = bool Function({
  required List<int> messageBytes,
  required String signatureBase64,
  required String publicKeyHex,
});

/// Represents a parsed Semantic Version (supporting 3-part and 4-part versions,
/// pre-release identifiers, and build metadata per SemVer 2.0.0).
class SemVer implements Comparable<SemVer> {
  final int major;
  final int minor;
  final int patch;
  final int revision;
  final bool hasFourthPart;
  final List<String> preRelease;
  final String? buildMetadata;

  const SemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.revision = 0,
    this.hasFourthPart = false,
    this.preRelease = const [],
    this.buildMetadata,
  });

  bool get isPreRelease => preRelease.isNotEmpty;

  /// Parses a version string such as `"v0.1.0"`, `"0.2.0-beta.1+42"`, or `"0.1.0.0"`.
  /// Returns `null` if the string is not a valid semantic version.
  static SemVer? tryParse(String raw) {
    String cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1).trim();
    }
    if (cleaned.isEmpty) return null;

    String? buildMeta;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      buildMeta = cleaned.substring(plusIdx + 1).trim();
      cleaned = cleaned.substring(0, plusIdx).trim();
      if (buildMeta.isEmpty ||
          !RegExp(r'^[0-9A-Za-z.\-]+$').hasMatch(buildMeta)) {
        return null;
      }
    }

    List<String> preParts = const [];
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      final preRaw = cleaned.substring(dashIdx + 1).trim();
      cleaned = cleaned.substring(0, dashIdx).trim();
      if (preRaw.isEmpty) return null;
      final splitPre = preRaw.split('.');
      for (final id in splitPre) {
        if (id.isEmpty || !RegExp(r'^[0-9A-Za-z\-]+$').hasMatch(id)) {
          return null;
        }
      }
      preParts = List<String>.unmodifiable(splitPre);
    }

    final coreParts = cleaned.split('.');
    if (coreParts.length < 3 || coreParts.length > 4) {
      return null;
    }

    final parsedNums = <int>[];
    for (final part in coreParts) {
      if (part.isEmpty || !RegExp(r'^\d+$').hasMatch(part)) {
        return null;
      }
      final val = int.tryParse(part);
      if (val == null || val < 0) return null;
      parsedNums.add(val);
    }

    return SemVer(
      major: parsedNums[0],
      minor: parsedNums[1],
      patch: parsedNums[2],
      revision: coreParts.length == 4 ? parsedNums[3] : 0,
      hasFourthPart: coreParts.length == 4,
      preRelease: preParts,
      buildMetadata: buildMeta,
    );
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (revision != other.revision) return revision.compareTo(other.revision);

    // Normal version has higher precedence than a pre-release version (1.0.0 > 1.0.0-alpha)
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty && other.preRelease.isNotEmpty) return 1;
    if (preRelease.isNotEmpty && other.preRelease.isEmpty) return -1;

    final minLen = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (int i = 0; i < minLen; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;

      final aNum = RegExp(r'^\d+$').hasMatch(a) ? int.tryParse(a) : null;
      final bNum = RegExp(r'^\d+$').hasMatch(b) ? int.tryParse(b) : null;

      if (aNum != null && bNum != null) {
        final cmp = aNum.compareTo(bNum);
        if (cmp != 0) return cmp;
      } else if (aNum != null && bNum == null) {
        return -1;
      } else if (aNum == null && bNum != null) {
        return 1;
      } else {
        final cmp = a.compareTo(b);
        if (cmp != 0) return cmp;
      }
    }

    return preRelease.length.compareTo(other.preRelease.length);
  }

  bool operator >(SemVer other) => compareTo(other) > 0;
  bool operator <(SemVer other) => compareTo(other) < 0;
  bool operator >=(SemVer other) => compareTo(other) >= 0;
  bool operator <=(SemVer other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is SemVer && compareTo(other) == 0;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, revision, Object.hashAll(preRelease));

  String get normalizedCore =>
      revision != 0 ? '$major.$minor.$patch.$revision' : '$major.$minor.$patch';

  @override
  String toString() {
    final pre = preRelease.isNotEmpty ? '-${preRelease.join('.')}' : '';
    return '$normalizedCore$pre';
  }
}

/// Represents a downloadable asset attached to a release.
class ReleaseAsset {
  final String name;
  final String browserDownloadUrl;
  final int sizeBytes;
  final String contentType;
  final String? sha256Hex;

  const ReleaseAsset({
    required this.name,
    required this.browserDownloadUrl,
    required this.sizeBytes,
    this.contentType = '',
    this.sha256Hex,
  });

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    return ReleaseAsset(
      name: (json['name'] ?? json['filename'] ?? '').toString().trim(),
      browserDownloadUrl:
          (json['browser_download_url'] ?? json['url'] ?? '').toString().trim(),
      sizeBytes: (json['size'] ?? json['sizeBytes'] as num?)?.toInt() ?? 0,
      contentType: (json['content_type'] ?? json['kind'] ?? '').toString().trim(),
      sha256Hex: (json['sha256'] ?? json['sha256_hex'])?.toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'browser_download_url': browserDownloadUrl,
        'size': sizeBytes,
        'content_type': contentType,
        if (sha256Hex != null) 'sha256': sha256Hex,
      };
}

/// Represents a parsed and sanitized Beside Release.
class ReleaseInfo {
  final String tagName;
  final String version;
  final SemVer semVer;
  final int buildNumber;
  final String platform;
  final String title;
  final String publishedAt;
  final String bodyMarkdown;
  final String htmlUrl;
  final bool isDraft;
  final bool isPrerelease;
  final List<ReleaseAsset> assets;

  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.semVer,
    this.buildNumber = 0,
    this.platform = '',
    required this.title,
    required this.publishedAt,
    required this.bodyMarkdown,
    required this.htmlUrl,
    required this.isDraft,
    required this.isPrerelease,
    required this.assets,
  });

  String get formattedDate {
    if (publishedAt.isEmpty) return BesideVersion.releaseDate;
    final parsed = DateTime.tryParse(publishedAt);
    if (parsed == null) {
      return publishedAt.length >= 10
          ? publishedAt.substring(0, 10)
          : publishedAt;
    }
    final local = parsed.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Selects the Windows Setup `.exe` asset (`Beside-Setup-v*-x64.exe` preferred).
  ReleaseAsset? selectWindowsInstallerAsset() {
    final validAssets = assets.where(
      (a) =>
          a.name.toLowerCase().endsWith('.exe') &&
          UpdateSecurityValidator.isAllowedDownloadUrl(
            a.browserDownloadUrl,
          ),
    );
    for (final a in validAssets) {
      final lower = a.name.toLowerCase();
      if (lower.startsWith('beside-setup-') && lower.endsWith('-x64.exe')) {
        return a;
      }
    }
    for (final a in validAssets) {
      if (a.name.toLowerCase().contains('setup')) {
        return a;
      }
    }
    return validAssets.isNotEmpty ? validAssets.first : null;
  }

  /// Selects the Windows portable `.zip` asset (`Beside-v*-Windows-x64.zip` preferred).
  ReleaseAsset? selectWindowsPortableZipAsset() {
    final validAssets = assets.where(
      (a) =>
          a.name.toLowerCase().endsWith('.zip') &&
          UpdateSecurityValidator.isAllowedDownloadUrl(
            a.browserDownloadUrl,
          ),
    );
    for (final a in validAssets) {
      final lower = a.name.toLowerCase();
      if (lower.startsWith('beside-') &&
          lower.contains('windows') &&
          lower.endsWith('.zip')) {
        return a;
      }
    }
    return validAssets.isNotEmpty ? validAssets.first : null;
  }

  /// Selects the Android `.apk` asset (`Beside-v*-Android-arm64.apk` preferred).
  ReleaseAsset? selectAndroidApkAsset() {
    final validAssets = assets.where(
      (a) =>
          a.name.toLowerCase().endsWith('.apk') &&
          UpdateSecurityValidator.isAllowedDownloadUrl(
            a.browserDownloadUrl,
          ),
    );
    for (final a in validAssets) {
      final lower = a.name.toLowerCase();
      if (lower.startsWith('beside-') &&
          lower.contains('android') &&
          lower.endsWith('.apk')) {
        return a;
      }
    }
    return validAssets.isNotEmpty ? validAssets.first : null;
  }

  /// Selects the `SHA256SUMS.txt` checksums asset.
  ReleaseAsset? selectChecksumsAsset() {
    final expectedName = BesideVersion.checksumsAssetName.toLowerCase();
    for (final a in assets) {
      if (!UpdateSecurityValidator.isAllowedDownloadUrl(
        a.browserDownloadUrl,
      )) {
        continue;
      }
      final lower = a.name.toLowerCase();
      if (lower == expectedName ||
          lower == 'sha256sums.txt' ||
          lower == 'sha256sums') {
        return a;
      }
    }
    return null;
  }

  /// Parses release metadata from either the new platform JSON schema
  /// (`releases/<platform>/latest.json`) or the legacy GitHub Releases JSON.
  static ReleaseInfo? fromJson(
    Map<String, dynamic> json, {
    String? targetPlatform,
  }) {
    // 1. Detect new platform JSON schema
    if (json.containsKey('schemaVersion') || json.containsKey('platform')) {
      final platform = (json['platform'] ?? '').toString().trim().toLowerCase();
      if (targetPlatform != null &&
          targetPlatform.isNotEmpty &&
          platform.isNotEmpty &&
          platform != targetPlatform.toLowerCase()) {
        return null;
      }

      final rawVersion = (json['version'] ?? '').toString().trim();
      final semVer = SemVer.tryParse(rawVersion);
      if (semVer == null) return null;

      final buildNum = (json['buildNumber'] as num?)?.toInt() ??
          (json['versionCode'] as num?)?.toInt() ??
          0;
      final channel = (json['channel'] ?? 'stable').toString();
      final isPrerelease = channel != 'stable' || semVer.isPreRelease;
      final releaseNotes = (json['releaseNotes'] ?? '').toString();
      final safeBody =
          UpdateSecurityValidator.sanitizeReleaseNotesMarkdown(releaseNotes);

      final rawNotesUrl = (json['releaseNotesUrl'] ?? '').toString().trim();
      final defaultNotesUrl =
          '${BesideVersion.githubRepoUrl}/releases/tag/v$rawVersion';
      final htmlUrl =
          UpdateSecurityValidator.isAllowedWebPageUrl(rawNotesUrl)
              ? rawNotesUrl
              : defaultNotesUrl;

      final parsedAssets = <ReleaseAsset>[];
      final rawArtifacts = json['artifacts'];
      if (rawArtifacts is Map) {
        for (final entry in rawArtifacts.entries) {
          final art = entry.value;
          if (art is Map) {
            final artMap = Map<String, dynamic>.from(art);
            parsedAssets.add(ReleaseAsset(
              name: (artMap['filename'] ?? entry.key).toString(),
              browserDownloadUrl: (artMap['url'] ?? '').toString(),
              sizeBytes: (artMap['sizeBytes'] as num?)?.toInt() ?? 0,
              contentType: (artMap['kind'] ?? '').toString(),
              sha256Hex: (artMap['sha256'] ?? '').toString(),
            ));
          }
        }
      }

      return ReleaseInfo(
        tagName: 'v$rawVersion',
        version: semVer.toString(),
        semVer: semVer,
        buildNumber: buildNum,
        platform: platform,
        title: 'Closr v$rawVersion',
        publishedAt: (json['releaseDate'] ?? '').toString().trim(),
        bodyMarkdown: safeBody,
        htmlUrl: htmlUrl,
        isDraft: false,
        isPrerelease: isPrerelease,
        assets: List<ReleaseAsset>.unmodifiable(parsedAssets),
      );
    }

    // 2. Fallback to legacy GitHub Releases JSON schema
    final rawTag = (json['tag_name'] ?? json['name'] ?? '').toString().trim();
    final semVer = SemVer.tryParse(rawTag);
    if (semVer == null) return null;

    final isDraft = json['draft'] == true;
    final isPrerelease = json['prerelease'] == true || semVer.isPreRelease;
    final rawTitle = (json['name'] ?? '').toString().trim();
    final title = rawTitle.isNotEmpty ? rawTitle : 'Closr v${semVer.toString()}';
    final publishedAt =
        (json['published_at'] ?? json['created_at'] ?? '').toString().trim();
    final rawBody = (json['body'] ?? '').toString();
    final safeBody =
        UpdateSecurityValidator.sanitizeReleaseNotesMarkdown(rawBody);

    final rawHtmlUrl = (json['html_url'] ?? '').toString().trim();
    final defaultHtmlUrl =
        '${BesideVersion.githubRepoUrl}/releases/tag/$rawTag';
    final htmlUrl =
        UpdateSecurityValidator.isAllowedWebPageUrl(rawHtmlUrl)
            ? rawHtmlUrl
            : defaultHtmlUrl;

    final rawAssets = json['assets'];
    final parsedAssets = <ReleaseAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is Map<String, dynamic>) {
          parsedAssets.add(ReleaseAsset.fromJson(item));
        } else if (item is Map) {
          parsedAssets.add(
            ReleaseAsset.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return ReleaseInfo(
      tagName: rawTag,
      version: semVer.toString(),
      semVer: semVer,
      buildNumber: 0,
      platform: targetPlatform ?? '',
      title: title,
      publishedAt: publishedAt,
      bodyMarkdown: safeBody,
      htmlUrl: htmlUrl,
      isDraft: isDraft,
      isPrerelease: isPrerelease,
      assets: List<ReleaseAsset>.unmodifiable(parsedAssets),
    );
  }

  Map<String, dynamic> toJson() => {
        'tag_name': tagName,
        'name': title,
        'published_at': publishedAt,
        'body': bodyMarkdown,
        'html_url': htmlUrl,
        'draft': isDraft,
        'prerelease': isPrerelease,
        'build_number': buildNumber,
        'platform': platform,
        'assets': assets.map((a) => a.toJson()).toList(),
      };
}

/// Security validator for URLs, filenames, SHA-256 checksums, and Markdown release notes.
class UpdateSecurityValidator {
  static const Set<String> defaultAllowedHosts = {
    'github.com',
    'api.github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'raw.githubusercontent.com',
    'codeload.github.com',
    'beside-license-worker.khthisald.workers.dev',
  };

  static const Set<String> _reservedWindowsNames = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'CONIN\$',
    'CONOUT\$',
    'CLOCK\$',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'COM\u00B9',
    'COM\u00B2',
    'COM\u00B3',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
    'LPT\u00B9',
    'LPT\u00B2',
    'LPT\u00B3',
  };

  /// Validates that an asset or redirect URL uses HTTPS and points to an allow-listed host.
  static bool isAllowedDownloadUrl(String rawUrl, {Set<String>? extraAllowedHosts}) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    final host = uri.host.toLowerCase();
    if (defaultAllowedHosts.contains(host) || host == 'github.io' || host.endsWith('.github.io')) return true;
    if (extraAllowedHosts != null && extraAllowedHosts.contains(host)) return true;

    final officialHost =
        Uri.tryParse(BesideVersion.websiteUrl)?.host.toLowerCase() ?? '';
    if (officialHost.isNotEmpty && host == officialHost) return true;
    return false;
  }

  /// Backwards-compatible alias for existing call sites.
  static bool isAllowedGithubDownloadUrl(String rawUrl) =>
      isAllowedDownloadUrl(rawUrl);

  /// Validates that a web page URL (`html_url` or `releaseNotesUrl`) uses HTTPS on an allowed host.
  static bool isAllowedWebPageUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;
    final host = uri.host.toLowerCase();
    final officialHost =
        Uri.tryParse(BesideVersion.websiteUrl)?.host.toLowerCase() ?? '';
    return host == 'github.com' ||
        host == 'www.github.com' ||
        (officialHost.isNotEmpty && host == officialHost);
  }

  /// Backwards-compatible alias for existing call sites.
  static bool isAllowedGithubPageUrl(String rawUrl) =>
      isAllowedWebPageUrl(rawUrl);

  /// Validates whether a link in release notes Markdown is an HTTPS URL and whether
  /// its host is allow-listed (no confirmation prompt required) or requires user confirmation.
  static LinkValidationResult classifyMarkdownLink(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const LinkValidationResult(
        isHttps: false,
        isAllowListedHost: false,
        normalizedUrl: '',
        host: '',
      );
    }

    final host = uri.host.toLowerCase();
    final officialWebsiteHost =
        Uri.tryParse(BesideVersion.websiteUrl)?.host.toLowerCase() ?? '';
    final isAllowListed = host == 'github.com' ||
        host == 'www.github.com' ||
        host == 'github.io' ||
        host.endsWith('.github.io') ||
        host == 'beside-license-worker.khthisald.workers.dev' ||
        (officialWebsiteHost.isNotEmpty && host == officialWebsiteHost);

    return LinkValidationResult(
      isHttps: true,
      isAllowListedHost: isAllowListed,
      normalizedUrl: uri.toString(),
      host: host,
    );
  }

  /// Sanitizes a downloaded asset file name, rejecting path traversal, reserved names,
  /// forbidden characters, and unexpected extensions.
  static String? sanitizeAssetFileName(String rawName) {
    String cleaned = rawName.trim();
    if (cleaned.isEmpty) return null;

    if (cleaned.contains('/') ||
        cleaned.contains('\\') ||
        cleaned.contains('..')) {
      return null;
    }

    cleaned = cleaned.replaceAll(
      RegExp(r'[\x00-\x1F\x7F<>:"/\\|?*\u200E\u200F\u202A-\u202E\u2066-\u2069]'),
      '_',
    );
    cleaned = cleaned.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (cleaned.isEmpty || cleaned.length > 180) return null;

    final dotIdx = cleaned.indexOf('.');
    final stem = (dotIdx == -1 ? cleaned : cleaned.substring(0, dotIdx))
        .replaceAll(RegExp(r'[.\s]+$'), '')
        .toUpperCase();
    if (stem.isEmpty || _reservedWindowsNames.contains(stem)) {
      return null;
    }

    final lower = cleaned.toLowerCase();
    if (!lower.endsWith('.exe') &&
        !lower.endsWith('.zip') &&
        !lower.endsWith('.apk')) {
      return null;
    }

    return cleaned;
  }

  /// Truncates release notes above 100 KB and neutralizes raw HTML tags and unsafe schemes
  /// so Markdown rendering never executes HTML/scripts or auto-fetches remote images.
  static String sanitizeReleaseNotesMarkdown(String rawBody) {
    if (rawBody.trim().isEmpty) {
      return '*No release notes provided for this version.*';
    }

    String text = rawBody.replaceAll('\r\n', '\n');
    bool truncated = false;
    final utf8Bytes = utf8.encode(text);
    if (utf8Bytes.length > kMaxReleaseNotesBytes) {
      truncated = true;
      text = utf8.decode(
        utf8Bytes.sublist(0, kMaxReleaseNotesBytes),
        allowMalformed: true,
      );
    }

    text = text.replaceAll(
      RegExp(
        r'<\s*(script|style|iframe|object|embed|svg|form|applet|meta|link)\b[^>]*>[\s\S]*?<\s*/\s*\1\s*>',
        caseSensitive: false,
      ),
      '',
    );

    text = text.replaceAll(
      RegExp(r'</?[A-Za-z!][^>]*>'),
      '',
    );

    text = text.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\(([^)]+)\)'),
      (m) {
        final alt = (m.group(1) ?? '').trim();
        return alt.isNotEmpty ? '[Image: $alt]' : '[Image]';
      },
    );

    if (truncated) {
      text = '$text\n\n… *(Release notes truncated)*';
    }

    return text.trim().isEmpty
        ? '*No release notes provided for this version.*'
        : text;
  }

  /// Parses a `SHA256SUMS.txt` file into a map of `{filename: sha256_lowercase_hex}`.
  static Map<String, String> parseSha256Sums(String content) {
    final result = <String, String>{};
    final lines = content.split(RegExp(r'\r?\n'));
    final lineRegex = RegExp(r'^([0-9a-fA-F]{64})\s+\*?([^\r\n]+)$');
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = lineRegex.firstMatch(line);
      if (match != null) {
        final hash = match.group(1)!.toLowerCase();
        final filePart = match
            .group(2)!
            .trim()
            .split(RegExp(r'[\\/]'))
            .last
            .trim();
        if (filePart.isNotEmpty) {
          result[filePart] = hash;
          result[filePart.toLowerCase()] = hash;
        }
      }
    }
    return result;
  }
}

/// Verifies Ed25519 signatures on canonical release feed metadata.
class FeedSignatureVerifier {
  /// Trusted Ed25519 public keys for release feed verification (32 bytes hex).
  static const String primaryPublicKeyHex =
      '8ef1d9c84bc315f4261821c60133f0694c881fe6fd90ebf1074136d129f622eb';
  static const String backupPublicKeyHex = '';

  static Uint8List _hexDecode(String hex) {
    final clean = hex.trim().toLowerCase();
    final result = Uint8List(clean.length ~/ 2);
    for (int i = 0; i < result.length; i++) {
      result[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return result;
  }

  /// Default cryptographic Ed25519 verifier using package:ed25519_edwards.
  static bool defaultEd25519Verifier({
    required List<int> messageBytes,
    required String signatureBase64,
    required String publicKeyHex,
  }) {
    try {
      final cleanPubHex = publicKeyHex.trim().toLowerCase();
      if (cleanPubHex.length != 64 || !RegExp(r'^[0-9a-f]+$').hasMatch(cleanPubHex)) {
        return false;
      }
      final pubBytes = _hexDecode(cleanPubHex);
      final sigBytes = Uint8List.fromList(base64Decode(signatureBase64.trim()));
      if (pubBytes.length != 32 || sigBytes.length != 64) {
        return false;
      }
      final publicKey = ed.PublicKey(pubBytes);
      return ed.verify(publicKey, Uint8List.fromList(messageBytes), sigBytes);
    } catch (_) {
      return false;
    }
  }

  static bool verifyFeedSignature({
    required String rawJson,
    required Map<String, dynamic> metadataJson,
    Ed25519VerifierHook? verifier,
    String? testPublicKeyHex,
    bool allowUnsignedTest = false,
  }) {
    final effectivePrimary = testPublicKeyHex ?? primaryPublicKeyHex;
    final hasKeysConfigured =
        effectivePrimary.isNotEmpty || backupPublicKeyHex.isNotEmpty;

    final signature = metadataJson['signature'];

    // Fail closed: In production mode, if no public keys are configured in this client,
    // reject the feed immediately! Never silently accept updates without verification.
    if (!hasKeysConfigured) {
      if (allowUnsignedTest) {
        return true;
      }
      return false;
    }

    // Keys ARE configured: signature is strictly required (unless explicit test bypass is set)
    if (signature == null || (signature is String && signature.trim().isEmpty)) {
      return allowUnsignedTest;
    }

    final effectiveVerifier = verifier ?? defaultEd25519Verifier;
    final canonicalJson = getCanonicalJsonString(metadataJson);
    final messageBytes = utf8.encode(canonicalJson);
    final sigStr = signature.toString().trim();

    if (effectivePrimary.isNotEmpty &&
        effectiveVerifier(
          messageBytes: messageBytes,
          signatureBase64: sigStr,
          publicKeyHex: effectivePrimary,
        )) {
      return true;
    }

    if (backupPublicKeyHex.isNotEmpty &&
        effectiveVerifier(
          messageBytes: messageBytes,
          signatureBase64: sigStr,
          publicKeyHex: backupPublicKeyHex,
        )) {
      return true;
    }

    return false;
  }

  /// Canonical form of the signed payload. Only the ROOT-level `signature` field is excluded:
  /// stripping a key named `signature` at any depth let an attacker alter nested fields of that name
  /// without invalidating the feed signature. (Signers use the identical rule.)
  static dynamic _canonicalize(dynamic obj, {bool root = true}) {
    if (obj == null || obj is! Map) {
      if (obj is List) {
        return obj.map((e) => _canonicalize(e, root: false)).toList();
      }
      return obj;
    }
    final sortedKeys = obj.keys.map((k) => k.toString()).toList()..sort();
    final result = <String, dynamic>{};
    for (final key in sortedKeys) {
      if (root && key == 'signature') continue;
      result[key] = _canonicalize(obj[key], root: false);
    }
    return result;
  }

  static String getCanonicalJsonString(Map<String, dynamic> metadata) {
    final canonical = _canonicalize(metadata);
    return jsonEncode(canonical);
  }
}

class LinkValidationResult {
  final bool isHttps;
  final bool isAllowListedHost;
  final String normalizedUrl;
  final String host;

  const LinkValidationResult({
    required this.isHttps,
    required this.isAllowListedHost,
    required this.normalizedUrl,
    required this.host,
  });
}

enum UpdateCheckStatus {
  idle,
  checking,
  upToDate,
  updateAvailable,
  rateLimited,
  error,
}

class UpdateCheckResult {
  final UpdateCheckStatus status;
  final ReleaseInfo? latestRelease;
  final bool isUpdateAvailable;
  final bool isSkippedVersion;
  final String message;
  final DateTime checkedAt;
  final String? etag;
  final DateTime? rateLimitResetAt;

  const UpdateCheckResult({
    required this.status,
    required this.checkedAt,
    this.latestRelease,
    this.isUpdateAvailable = false,
    this.isSkippedVersion = false,
    this.message = '',
    this.etag,
    this.rateLimitResetAt,
  });
}

class UpdateSecurityException implements Exception {
  final String message;
  const UpdateSecurityException(this.message);
  @override
  String toString() => message;
}

class UpdateVerificationException implements Exception {
  final String message;
  const UpdateVerificationException(this.message);
  @override
  String toString() => message;
}

/// Service that checks Beside release feeds for updates and downloads + verifies
/// release assets against SHA-256 and Ed25519 signatures.
class UpdateService {
  final http.Client? _injectedClient;
  http.Client? _defaultClient;
  final String owner;
  final String repo;
  final String currentVersion;
  final String platform;
  final int currentBuildNumber;
  final List<String>? customEndpoints;
  final Ed25519VerifierHook? signatureVerifierHook;
  final String? testPublicKeyHex;
  final bool allowUnsignedTest;
  final DateTime Function() _now;

  /// Optional custom domain for update checking.
  static const String customUpdateDomain = '';

  /// Ordered endpoint templates list (strictly Worker proxy + GitHub Pages, no api.github.com fallback).
  static const List<String> defaultEndpointTemplates = kDefaultFeedEndpointTemplates;

  static List<String> getEndpointsForPlatform(
    String platform, {
    String? owner,
    String? repo,
  }) {
    final list = <String>[];
    if (customUpdateDomain.isNotEmpty) {
      final cleanBase = customUpdateDomain.replaceAll(RegExp(r'/+$'), '');
      list.add('$cleanBase/api/v1/releases/$platform/latest');
    }
    final effectiveOwner = owner ?? kDefaultNewPublicOwner;
    final effectiveRepo = repo ?? kDefaultNewPublicRepo;
    for (final template in defaultEndpointTemplates) {
      list.add(
        template
            .replaceAll('{platform}', platform)
            .replaceAll('{owner}', effectiveOwner)
            .replaceAll('{repo}', effectiveRepo),
      );
    }
    return List.unmodifiable(list);
  }

  UpdateService({
    http.Client? httpClient,
    this.owner = kDefaultNewPublicOwner,
    this.repo = kDefaultNewPublicRepo,
    this.currentVersion = BesideVersion.version,
    this.platform = BesideVersion.platform,
    this.currentBuildNumber = BesideVersion.buildNumber,
    this.customEndpoints,
    this.signatureVerifierHook,
    this.testPublicKeyHex,
    this.allowUnsignedTest = false,
    DateTime Function()? clock,
  })  : _injectedClient = httpClient,
        _now = clock ?? DateTime.now;

  http.Client get _client => _injectedClient ?? (_defaultClient ??= http.Client());

  Map<String, String> _buildApiHeaders({String? etag}) {
    final headers = <String, String>{
      'Accept': 'application/json, application/vnd.github+json, text/plain',
      'User-Agent': 'Closr/$currentVersion',
    };
    if (etag != null && etag.trim().isNotEmpty) {
      headers['If-None-Match'] = etag.trim();
    }
    return headers;
  }

  /// Returns true if an automatic update check should run now.
  static bool shouldRunAutomaticCheck({
    required bool checkAutomaticallyEnabled,
    required DateTime? lastCheckedAt,
    required DateTime? rateLimitResetAt,
    DateTime? now,
  }) {
    if (!checkAutomaticallyEnabled) return false;
    final currentNow = now ?? DateTime.now();
    if (rateLimitResetAt != null && currentNow.isBefore(rateLimitResetAt)) {
      return false;
    }
    if (lastCheckedAt == null) return true;
    final elapsed = currentNow.difference(lastCheckedAt);
    if (elapsed.isNegative) return true;
    return elapsed >= kAutoUpdateCheckInterval;
  }

  List<String> _resolveEndpoints({required bool includePreReleases}) {
    if (customEndpoints != null && customEndpoints!.isNotEmpty) {
      return customEndpoints!;
    }
    final baseEndpoints = getEndpointsForPlatform(platform, owner: owner, repo: repo);
    if (!includePreReleases) return baseEndpoints;

    return baseEndpoints.map((ep) {
      if (ep.endsWith('/releases/latest')) {
        return ep.replaceFirst('/releases/latest', '/releases?per_page=20');
      }
      return ep;
    }).toList();
  }

  /// Checks for updates using the ordered endpoint list.
  /// Falls back only on network error, 5xx, or invalid response.
  Future<UpdateCheckResult> checkForUpdates({
    bool includePreReleases = false,
    String? cachedEtag,
    ReleaseInfo? cachedRelease,
    String? skippedVersion,
    DateTime? rateLimitResetAt,
    bool isManual = false,
    List<String>? customEndpoints,
  }) async {
    final now = _now();

    if (rateLimitResetAt != null && now.isBefore(rateLimitResetAt)) {
      final mins = rateLimitResetAt.difference(now).inMinutes + 1;
      return UpdateCheckResult(
        status: UpdateCheckStatus.rateLimited,
        checkedAt: now,
        latestRelease: cachedRelease,
        rateLimitResetAt: rateLimitResetAt,
        message:
            'GitHub API rate limit active. Please try again in about $mins minute${mins == 1 ? '' : 's'}.',
      );
    }

    final currentSemVer =
        SemVer.tryParse(currentVersion) ??
        const SemVer(major: 0, minor: 1, patch: 0);
    final currentBuild = currentBuildNumber;

    final endpoints = customEndpoints ??
        _resolveEndpoints(includePreReleases: includePreReleases);

    final errors = <String>[];

    for (final endpointStr in endpoints) {
      try {
        final uri = Uri.parse(endpointStr);
        final response = await _client
            .get(
              uri,
              headers: _buildApiHeaders(
                etag: cachedRelease != null ? cachedEtag : null,
              ),
            )
            .timeout(kUpdateCheckTimeout);

        final newEtag =
            response.headers['etag'] ?? response.headers['ETag'] ?? cachedEtag;
        final parsedReset = _parseRateLimitReset(response.headers);
        final remaining =
            response.headers['x-ratelimit-remaining'] ??
            response.headers['X-RateLimit-Remaining'];

        // 304 Not Modified
        if (response.statusCode == 304 && cachedRelease != null) {
          return _evaluateRelease(
            release: cachedRelease,
            currentSemVer: currentSemVer,
            currentBuildNumber: currentBuild,
            includePreReleases: includePreReleases,
            skippedVersion: skippedVersion,
            isManual: isManual,
            checkedAt: now,
            etag: newEtag,
            targetPlatform: platform,
          );
        }

        // Rate limit: stop immediately and return rateLimited status
        if (response.statusCode == 429 ||
            (response.statusCode == 403 &&
                (remaining == '0' || parsedReset != null))) {
          final resetTime =
              parsedReset ?? now.add(const Duration(minutes: 15));
          final mins = resetTime.isAfter(now)
              ? resetTime.difference(now).inMinutes + 1
              : 15;
          return UpdateCheckResult(
            status: UpdateCheckStatus.rateLimited,
            checkedAt: now,
            latestRelease: cachedRelease,
            etag: cachedEtag,
            rateLimitResetAt: resetTime,
            message:
                'GitHub API rate limit reached (60 requests/hour). Please try again in $mins minute${mins == 1 ? '' : 's'}.',
          );
        }

        // 404 Not Found (e.g. no release on this endpoint yet)
        if (response.statusCode == 404) {
          errors.add('Endpoint $uri returned 404');
          continue;
        }

        // 5xx Server Error
        if (response.statusCode >= 500) {
          errors.add('Endpoint $uri returned HTTP ${response.statusCode}');
          continue;
        }

        if (response.statusCode != 200) {
          errors.add('Endpoint $uri returned HTTP ${response.statusCode}');
          continue;
        }

        // Captive portal detection: Content-Type must not be HTML
        final contentType = (response.headers['content-type'] ??
                response.headers['Content-Type'] ?? '')
            .toLowerCase();
        if (contentType.contains('text/html')) {
          errors.add('Captive portal detected at $uri (returned HTML)');
          continue;
        }

        dynamic decoded;
        try {
          final bodyText =
              utf8.decode(response.bodyBytes, allowMalformed: true).trim();
          if (!bodyText.startsWith('{') && !bodyText.startsWith('[')) {
            throw const FormatException('Expected JSON object or array');
          }
          decoded = jsonDecode(bodyText);
        } catch (e) {
          errors.add('Received malformed release metadata: $e');
          continue;
        }

        // Map payload (platform feed latest.json or single release)
        if (decoded is Map<String, dynamic> || decoded is Map) {
          final map = Map<String, dynamic>.from(decoded as Map);

          // If this is our platform metadata schema:
          if (map.containsKey('platform') || map.containsKey('schemaVersion')) {
            final feedPlatform =
                (map['platform'] ?? '').toString().trim().toLowerCase();
            if (feedPlatform.isNotEmpty &&
                feedPlatform != platform.toLowerCase()) {
              errors.add(
                'Platform mismatch at $uri: expected $platform, got $feedPlatform',
              );
              continue;
            }

            final sigValid = FeedSignatureVerifier.verifyFeedSignature(
              rawJson: jsonEncode(map),
              metadataJson: map,
              verifier: signatureVerifierHook,
              testPublicKeyHex: testPublicKeyHex,
              allowUnsignedTest: allowUnsignedTest,
            );
            if (!sigValid) {
              errors.add('Signature verification failed for $uri');
              continue;
            }
          }

          final parsed = ReleaseInfo.fromJson(map, targetPlatform: platform);
          if (parsed == null) {
            errors.add('Failed to parse release metadata from $uri');
            continue;
          }

          return _evaluateRelease(
            release: parsed,
            currentSemVer: currentSemVer,
            currentBuildNumber: currentBuild,
            includePreReleases: includePreReleases,
            skippedVersion: skippedVersion,
            isManual: isManual,
            checkedAt: now,
            etag: newEtag,
            targetPlatform: platform,
          );
        }

        // List payload (GitHub Releases listing)
        if (decoded is List) {
          ReleaseInfo? bestRelease;
          for (final item in decoded) {
            if (item is! Map) continue;
            final parsed = ReleaseInfo.fromJson(
              Map<String, dynamic>.from(item),
              targetPlatform: platform,
            );
            if (parsed == null || parsed.isDraft) continue;
            if (!includePreReleases && parsed.isPrerelease) continue;
            if (bestRelease == null || parsed.semVer > bestRelease.semVer) {
              bestRelease = parsed;
            }
          }
          if (bestRelease != null) {
            return _evaluateRelease(
              release: bestRelease,
              currentSemVer: currentSemVer,
              currentBuildNumber: currentBuild,
              includePreReleases: includePreReleases,
              skippedVersion: skippedVersion,
              isManual: isManual,
              checkedAt: now,
              etag: newEtag,
              targetPlatform: platform,
            );
          } else {
            return UpdateCheckResult(
              status: UpdateCheckStatus.upToDate,
              checkedAt: now,
              latestRelease: cachedRelease,
              etag: newEtag,
              message: 'You are on the latest version (v$currentVersion).',
            );
          }
        }
      } on TimeoutException {
        errors.add('Timeout reaching $endpointStr');
        continue;
      } on SocketException {
        errors.add('Network error reaching $endpointStr');
        continue;
      } catch (e) {
        errors.add('Error at $endpointStr: $e');
        continue;
      }
    }

    // If all endpoints returned 404, the app is up to date (no releases on feeds)
    if (errors.isNotEmpty && errors.every((e) => e.contains('404'))) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: now,
        latestRelease: cachedRelease,
        etag: cachedEtag,
        message: 'You are on the latest version (v$currentVersion).',
      );
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.error,
      checkedAt: now,
      latestRelease: cachedRelease,
      etag: cachedEtag,
      message: errors.isNotEmpty
          ? errors.first
          : 'Could not check for updates right now.',
    );
  }

  UpdateCheckResult _evaluateRelease({
    required ReleaseInfo release,
    required SemVer currentSemVer,
    required int currentBuildNumber,
    required bool includePreReleases,
    required String? skippedVersion,
    required bool isManual,
    required DateTime checkedAt,
    required String? etag,
    required String targetPlatform,
  }) {
    if (release.isDraft) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: checkedAt,
        etag: etag,
        message: 'You are on the latest version (v$currentVersion).',
      );
    }
    if (release.isPrerelease && !includePreReleases) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: checkedAt,
        etag: etag,
        message: 'You are on the latest version (v$currentVersion).',
      );
    }

    // Downgrade protection: if remote semver < current semver, never offer
    if (release.semVer < currentSemVer) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        checkedAt: checkedAt,
        latestRelease: release,
        etag: etag,
        message: 'You are on the latest version (v$currentVersion).',
      );
    }

    // Monotonic comparison
    if (targetPlatform == 'android') {
      // Android: versionCode / buildNumber must strictly increase if SemVer is equal
      if (release.semVer == currentSemVer &&
          release.buildNumber <= currentBuildNumber) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          checkedAt: checkedAt,
          latestRelease: release,
          etag: etag,
          message: 'You are on the latest version (v$currentVersion).',
        );
      }
    } else {
      // Windows: if SemVer equal, buildNumber must increase
      if (release.semVer == currentSemVer &&
          release.buildNumber > 0 &&
          release.buildNumber <= currentBuildNumber) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          checkedAt: checkedAt,
          latestRelease: release,
          etag: etag,
          message: 'You are on the latest version (v$currentVersion).',
        );
      }
      if (release.semVer == currentSemVer && release.buildNumber == 0) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          checkedAt: checkedAt,
          latestRelease: release,
          etag: etag,
          message: 'You are on the latest version (v$currentVersion).',
        );
      }
    }

    final skippedSemVer = skippedVersion != null
        ? SemVer.tryParse(skippedVersion)
        : null;
    final isSkipped = skippedSemVer != null && skippedSemVer == release.semVer;

    return UpdateCheckResult(
      status: UpdateCheckStatus.updateAvailable,
      checkedAt: checkedAt,
      latestRelease: release,
      isUpdateAvailable: true,
      isSkippedVersion: isSkipped && !isManual,
      etag: etag,
      message: 'Update available: v${release.version}',
    );
  }

  DateTime? _parseRateLimitReset(Map<String, String> headers) {
    final raw =
        headers['x-ratelimit-reset'] ?? headers['X-RateLimit-Reset'];
    if (raw == null || raw.trim().isEmpty) return null;
    final epochSeconds = int.tryParse(raw.trim());
    if (epochSeconds == null || epochSeconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  }

  /// Sends a GET request while manually validating every redirect hop against
  /// [UpdateSecurityValidator.isAllowedDownloadUrl].
  Future<http.StreamedResponse> _sendWithValidatedRedirects(
    String initialUrl,
  ) async {
    if (!UpdateSecurityValidator.isAllowedDownloadUrl(initialUrl)) {
      throw const UpdateSecurityException(
        'Download blocked: URL is not an allow-listed HTTPS release host.',
      );
    }

    Uri currentUri = Uri.parse(initialUrl.trim());
    for (int hop = 0; hop <= kMaxAllowedRedirects; hop++) {
      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['User-Agent'] = 'Closr/$currentVersion'
        ..headers['Accept'] = 'application/octet-stream, text/plain, */*';

      final streamed = await _client.send(request).timeout(
            const Duration(seconds: 30),
          );

      final code = streamed.statusCode;
      if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
        await streamed.stream.drain<void>();
        final location =
            streamed.headers['location'] ?? streamed.headers['Location'];
        if (location == null || location.trim().isEmpty) {
          throw const UpdateSecurityException(
            'Download failed: redirect response missing Location header.',
          );
        }
        final nextUri = currentUri.resolve(location.trim());
        if (!UpdateSecurityValidator.isAllowedDownloadUrl(
          nextUri.toString(),
        )) {
          throw UpdateSecurityException(
            'Download blocked: redirect to untrusted host (${nextUri.host}) was rejected.',
          );
        }
        currentUri = nextUri;
        continue;
      }

      return streamed;
    }

    throw const UpdateSecurityException(
      'Download blocked: too many HTTP redirects.',
    );
  }

  /// Downloads and parses `SHA256SUMS.txt` from [release].
  Future<Map<String, String>> fetchReleaseChecksums(ReleaseInfo release) async {
    final checksumsAsset = release.selectChecksumsAsset();
    if (checksumsAsset == null) {
      throw const UpdateVerificationException(
        'Security verification failed: SHA256SUMS.txt asset is missing from this release.',
      );
    }

    final streamed = await _sendWithValidatedRedirects(
      checksumsAsset.browserDownloadUrl,
    );
    if (streamed.statusCode != 200) {
      await streamed.stream.drain<void>();
      throw UpdateVerificationException(
        'Could not download SHA256SUMS.txt (HTTP ${streamed.statusCode}).',
      );
    }

    final bytes = await streamed.stream.toBytes();
    final content = utf8.decode(bytes, allowMalformed: true);
    final map = UpdateSecurityValidator.parseSha256Sums(content);
    if (map.isEmpty) {
      throw const UpdateVerificationException(
        'Security verification failed: SHA256SUMS.txt did not contain any valid SHA-256 hashes.',
      );
    }
    return map;
  }

  /// Downloads [asset] from [release] into [destinationDirectory], verifying its
  /// SHA-256 hash before finalizing the file on disk.
  Future<String> downloadAndVerifyAsset({
    required ReleaseInfo release,
    required ReleaseAsset asset,
    required String destinationDirectory,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final sanitizedName = UpdateSecurityValidator.sanitizeAssetFileName(
      asset.name,
    );
    if (sanitizedName == null) {
      throw const UpdateSecurityException(
        'Download blocked: unsafe or unsupported asset filename.',
      );
    }

    if (!UpdateSecurityValidator.isAllowedDownloadUrl(
      asset.browserDownloadUrl,
    )) {
      throw const UpdateSecurityException(
        'Download blocked: asset URL is not on an allow-listed HTTPS host.',
      );
    }

    // 1. Locate expected SHA-256 hash (from metadata asset directly or SHA256SUMS.txt)
    String? expectedHash = asset.sha256Hex;
    if (expectedHash == null || expectedHash.length != 64) {
      final checksums = await fetchReleaseChecksums(release);
      expectedHash = checksums[sanitizedName] ??
          checksums[sanitizedName.toLowerCase()] ??
          checksums[asset.name] ??
          checksums[asset.name.toLowerCase()];
    }

    if (expectedHash == null || expectedHash.length != 64) {
      throw UpdateVerificationException(
        'Security verification failed: no valid SHA-256 checksum found for $sanitizedName.',
      );
    }

    // 2. Prepare destination directory and non-colliding file path
    final dir = Directory(destinationDirectory);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    final finalFile = _resolveNonCollidingFile(dir, sanitizedName);
    final partFile = File('${finalFile.path}.part');
    if (partFile.existsSync()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }

    // 3. Stream download to .part file while computing SHA-256
    IOSink? sink;
    try {
      final streamed = await _sendWithValidatedRedirects(
        asset.browserDownloadUrl,
      );
      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>();
        throw UpdateVerificationException(
          'Asset download failed (HTTP ${streamed.statusCode}).',
        );
      }

      final totalBytes = streamed.contentLength ?? asset.sizeBytes;
      int receivedBytes = 0;
      sink = partFile.openWrite();

      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        onProgress?.call(receivedBytes, totalBytes);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      // 4. Compute SHA-256 over the downloaded .part file
      final digest = await sha256.bind(partFile.openRead()).first;
      final actualHash = digest.toString().toLowerCase();

      if (actualHash != expectedHash.toLowerCase()) {
        try {
          if (partFile.existsSync()) {
            await partFile.delete();
          }
        } catch (_) {}
        throw const UpdateVerificationException(
          'Security verification failed: SHA-256 checksum mismatch! The downloaded file was deleted.',
        );
      }

      // 5. Promote verified .part file to final path
      final promoted = _resolveNonCollidingFile(dir, sanitizedName);
      await partFile.rename(promoted.path);
      return promoted.path;
    } catch (e) {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      try {
        if (partFile.existsSync()) {
          await partFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  File _resolveNonCollidingFile(Directory dir, String fileName) {
    final dotIdx = fileName.lastIndexOf('.');
    final stem = dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName;
    final ext = dotIdx > 0 ? fileName.substring(dotIdx) : '';

    File candidate = File('${dir.path}${Platform.pathSeparator}$fileName');
    int counter = 1;
    while (candidate.existsSync()) {
      candidate = File(
        '${dir.path}${Platform.pathSeparator}$stem ($counter)$ext',
      );
      counter++;
    }
    return candidate;
  }
}
