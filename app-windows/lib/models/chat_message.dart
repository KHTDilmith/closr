import 'dart:io';
import 'dart:math';

/// Generates collision-safe, monotonically unique identifiers with a prefix.
/// Combines microsecond timestamp, a monotonic counter, and cryptographically
/// secure random entropy: `<prefix>-<timestamp_micros>-<counter><random>`.
class BesideId {
  static final Random _rng = Random.secure();
  static int _counter = 0;

  static String generate([String prefix = 'msg']) {
    final now = DateTime.now().microsecondsSinceEpoch;
    _counter = (_counter + 1) & 0xFFFFFF;
    final rand = _rng.nextInt(0xFFFFFF);
    final suffix =
        '${_counter.toRadixString(16).padLeft(6, '0')}${rand.toRadixString(16).padLeft(6, '0')}';
    return '$prefix-$now-$suffix';
  }
}

enum ChatMessageType {
  text,
  file,
  photo,
  folder,
}

enum ChatMessageStatus {
  pending,
  sending,
  delivered,
  failed,
  waitingApproval,
  transferring,
  saved,
  cancelled,
  declined,
}

class ChatMessage {
  final String id;
  final String conversationFingerprint; // Peer's stable SPKI fingerprint
  final String senderFingerprint;
  final String senderName;
  final bool isOutgoing;
  final DateTime timestamp;
  ChatMessageType type;
  String? text;
  String? fileName;
  String? filePath;
  int fileSize;
  bool isFolder;
  int fileCount;
  ChatMessageStatus status;
  double progress; // 0.0 to 1.0
  double speedMbps;
  String? errorMessage;
  String? transferId;

  ChatMessage({
    required this.id,
    required this.conversationFingerprint,
    required this.senderFingerprint,
    required this.senderName,
    required this.isOutgoing,
    required this.timestamp,
    required this.type,
    this.text,
    this.fileName,
    this.filePath,
    this.fileSize = 0,
    this.isFolder = false,
    this.fileCount = 1,
    this.status = ChatMessageStatus.delivered,
    this.progress = 1.0,
    this.speedMbps = 0.0,
    this.errorMessage,
    this.transferId,
  });

  bool get isTextMessage => type == ChatMessageType.text;
  bool get isFileTransfer => type != ChatMessageType.text;
  bool get isImage {
    if (type == ChatMessageType.photo) return true;
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        name.endsWith('.png') ||
        name.endsWith('.webp') ||
        name.endsWith('.gif') ||
        name.endsWith('.bmp') ||
        name.endsWith('.heic');
  }

  bool get isVideo {
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.mp4') ||
        name.endsWith('.mkv') ||
        name.endsWith('.mov') ||
        name.endsWith('.avi') ||
        name.endsWith('.webm') ||
        name.endsWith('.wmv') ||
        name.endsWith('.flv') ||
        name.endsWith('.m4v');
  }

  bool get isAudio {
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.mp3') ||
        name.endsWith('.wav') ||
        name.endsWith('.flac') ||
        name.endsWith('.aac') ||
        name.endsWith('.ogg') ||
        name.endsWith('.m4a') ||
        name.endsWith('.wma') ||
        name.endsWith('.opus');
  }

  bool get isPdf {
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.pdf');
  }

  bool get isArchive {
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.zip') ||
        name.endsWith('.rar') ||
        name.endsWith('.7z') ||
        name.endsWith('.tar') ||
        name.endsWith('.gz') ||
        name.endsWith('.bz2') ||
        name.endsWith('.xz');
  }

  bool get isDocument {
    final name = (fileName ?? filePath ?? '').toLowerCase();
    return name.endsWith('.doc') ||
        name.endsWith('.docx') ||
        name.endsWith('.txt') ||
        name.endsWith('.rtf') ||
        name.endsWith('.xlsx') ||
        name.endsWith('.xls') ||
        name.endsWith('.pptx') ||
        name.endsWith('.ppt') ||
        name.endsWith('.csv') ||
        name.endsWith('.md');
  }

  bool get isActuallyFolder => isFolder && !isImage && fileCount > 1;

  bool get isActiveTransfer =>
      status == ChatMessageStatus.transferring ||
      status == ChatMessageStatus.sending ||
      status == ChatMessageStatus.waitingApproval;

  bool get localFileExists {
    if (filePath == null || filePath!.isEmpty) return false;
    try {
      if (isFolder || isActuallyFolder) {
        return Directory(filePath!).existsSync();
      }
      return File(filePath!).existsSync();
    } catch (_) {
      return false;
    }
  }

  bool get hasLocalThumbnail => isImage && localFileExists;

  String get middleTruncatedName {
    final name = fileName ?? ((isFolder || isActuallyFolder) ? 'Folder' : 'File');
    if (name.length <= 26) return name;
    final extIndex = name.lastIndexOf('.');
    if (extIndex > 0 && extIndex > name.length - 8) {
      final ext = name.substring(extIndex);
      final base = name.substring(0, extIndex);
      final keepStart = 16;
      final keepEnd = 4;
      if (base.length > keepStart + keepEnd) {
        return '${base.substring(0, keepStart)}...${base.substring(base.length - keepEnd)}$ext';
      }
    }
    return '${name.substring(0, 14)}...${name.substring(name.length - 8)}';
  }

  String get formattedSize {
    if (fileSize <= 0) return '0 B';
    if (fileSize < 1024) return '$fileSize B';
    if (fileSize < 1024 * 1024) {
      return '${(fileSize / 1024).toStringAsFixed(1)} KB';
    }
    if (fileSize < 1024 * 1024 * 1024) {
      return '${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(fileSize / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String get fileDetailsText {
    if (isImage) {
      final ext = (fileName != null && fileName!.contains('.'))
          ? fileName!.split('.').last.toUpperCase()
          : 'PHOTO';
      if (fileCount > 1) {
        return '$fileCount photos • $formattedSize';
      }
      return '$ext • $formattedSize';
    }
    if (isFolder || isActuallyFolder) {
      return 'Folder • $fileCount ${fileCount == 1 ? 'file' : 'files'} • $formattedSize';
    }
    if (fileCount > 1) {
      return '$fileCount files • $formattedSize';
    }
    final ext = (fileName != null && fileName!.contains('.'))
        ? fileName!.split('.').last.toUpperCase()
        : 'FILE';
    return '$ext • $formattedSize';
  }

  String get previewText {
    if (isTextMessage) return text ?? '';
    if (isImage) return 'Photo: $middleTruncatedName';
    if (isFolder || isActuallyFolder) return 'Folder: $middleTruncatedName';
    return middleTruncatedName;
  }

  ChatMessage copyWith({
    String? id,
    String? conversationFingerprint,
    String? senderFingerprint,
    String? senderName,
    bool? isOutgoing,
    DateTime? timestamp,
    ChatMessageType? type,
    String? text,
    String? fileName,
    String? filePath,
    int? fileSize,
    bool? isFolder,
    int? fileCount,
    ChatMessageStatus? status,
    double? progress,
    double? speedMbps,
    String? errorMessage,
    String? transferId,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      conversationFingerprint: conversationFingerprint ?? this.conversationFingerprint,
      senderFingerprint: senderFingerprint ?? this.senderFingerprint,
      senderName: senderName ?? this.senderName,
      isOutgoing: isOutgoing ?? this.isOutgoing,
      timestamp: timestamp ?? this.timestamp,
      type: type ?? this.type,
      text: text ?? this.text,
      fileName: fileName ?? this.fileName,
      filePath: filePath ?? this.filePath,
      fileSize: fileSize ?? this.fileSize,
      isFolder: isFolder ?? this.isFolder,
      fileCount: fileCount ?? this.fileCount,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      speedMbps: speedMbps ?? this.speedMbps,
      errorMessage: errorMessage ?? this.errorMessage,
      transferId: transferId ?? this.transferId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'conversationFingerprint': conversationFingerprint,
        'senderFingerprint': senderFingerprint,
        'senderName': senderName,
        'isOutgoing': isOutgoing,
        'timestamp': timestamp.toIso8601String(),
        'type': type.name,
        'text': text,
        'fileName': fileName,
        'filePath': filePath,
        'fileSize': fileSize,
        'isFolder': isFolder,
        'fileCount': fileCount,
        'status': status.name,
        'progress': progress,
        'speedMbps': speedMbps,
        'errorMessage': errorMessage,
        'transferId': transferId,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String? ?? BesideId.generate('msg'),
      conversationFingerprint: json['conversationFingerprint'] as String? ?? '',
      senderFingerprint: json['senderFingerprint'] as String? ?? '',
      senderName: json['senderName'] as String? ?? 'Device',
      isOutgoing: json['isOutgoing'] as bool? ?? false,
      timestamp: json['timestamp'] != null
          ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
          : DateTime.now(),
      type: ChatMessageType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => ChatMessageType.text,
      ),
      text: json['text'] as String?,
      fileName: json['fileName'] as String?,
      filePath: json['filePath'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      isFolder: json['isFolder'] as bool? ?? false,
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 1,
      status: ChatMessageStatus.values.firstWhere(
        (e) => e.name == json['status'],
        orElse: () => ChatMessageStatus.delivered,
      ),
      progress: (json['progress'] as num?)?.toDouble() ?? 1.0,
      speedMbps: (json['speedMbps'] as num?)?.toDouble() ?? 0.0,
      errorMessage: json['errorMessage'] as String?,
      transferId: json['transferId'] as String?,
    );
  }

  static String truncateMiddle(String name, [int maxLength = 24]) {
    if (name.length <= maxLength) return name;
    final dotIdx = name.lastIndexOf('.');
    final ext = (dotIdx > 0 && dotIdx >= name.length - 8) ? name.substring(dotIdx) : '';
    final keepEnd = ext.isNotEmpty ? ext.length + 3 : 6;
    final keepStart = maxLength - keepEnd - 3;
    if (keepStart <= 2) {
      return '${name.substring(0, (maxLength - 3).clamp(1, maxLength))}...';
    }
    return '${name.substring(0, keepStart)}...${name.substring(name.length - keepEnd)}';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  static String formatSpeed(double speedMbps) {
    if (speedMbps <= 0.0) return '';
    if (speedMbps < 1.0) {
      final kbps = speedMbps * 1024;
      return '${kbps.toStringAsFixed(1)} KB/s';
    }
    return '${speedMbps.toStringAsFixed(1)} MB/s';
  }
}
