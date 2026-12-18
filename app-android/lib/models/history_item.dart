import 'dart:io';
import 'chat_message.dart';

enum HistoryType { file, text }

class BesideHistoryItem {
  final String id;
  final HistoryType type;
  final bool isOutgoing; // true = Sent by this device, false = Received from peer
  final String peerName;
  final String peerFingerprint;
  final String title; // Filename or message snippet
  final String? content; // Full message content for text messages (in-memory only)
  final String? filePath; // Local path to received or sent file
  final bool isFolder; // true if this transfer was a directory tree
  final List<String> fileList; // List of filenames / relative paths if batch or folder
  final int totalBytes;
  final bool isSuccess;
  final String? error;
  final DateTime timestamp;
  final String? sessionId;
  final List<String> recipientNames;
  final int deliveredCount;
  final int failedCount;

  const BesideHistoryItem({
    required this.id,
    required this.type,
    required this.isOutgoing,
    required this.peerName,
    required this.peerFingerprint,
    required this.title,
    this.content,
    this.filePath,
    this.isFolder = false,
    this.fileList = const [],
    this.totalBytes = 0,
    this.isSuccess = true,
    this.error,
    required this.timestamp,
    this.sessionId,
    this.recipientNames = const [],
    this.deliveredCount = 0,
    this.failedCount = 0,
  });

  bool get isTextMessage => type == HistoryType.text;
  bool get isFileTransfer => type == HistoryType.file;
  bool get isMultiPeer => recipientNames.length > 1 || sessionId != null;
  bool get isDirectoryOrBatch {
    if (isFolder || fileList.length > 1) return true;
    if (filePath != null && filePath!.isNotEmpty) {
      try {
        return Directory(filePath!).existsSync();
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'isOutgoing': isOutgoing,
        'peerName': peerName,
        'peerFingerprint': peerFingerprint,
        'title': title,
        'content': content,
        'filePath': filePath,
        'isFolder': isFolder,
        'fileList': fileList,
        'totalBytes': totalBytes,
        'isSuccess': isSuccess,
        'error': error,
        'timestamp': timestamp.toIso8601String(),
        'sessionId': sessionId,
        'recipientNames': recipientNames,
        'deliveredCount': deliveredCount,
        'failedCount': failedCount,
      };

  /// Serializes metadata for persistent disk storage (`history.json`),
  /// stripping plaintext message bodies and snippets so sensitive text is never stored on disk.
  Map<String, dynamic> toPersistedJson() => {
        'id': id,
        'type': type.name,
        'isOutgoing': isOutgoing,
        'peerName': peerName,
        'peerFingerprint': peerFingerprint,
        'title': isTextMessage ? 'Text Message ($totalBytes B)' : title,
        'content': null,
        'filePath': isTextMessage ? null : filePath,
        'isFolder': isFolder,
        'fileList': fileList,
        'totalBytes': totalBytes,
        'isSuccess': isSuccess,
        'error': error,
        'timestamp': timestamp.toIso8601String(),
        'sessionId': sessionId,
        'recipientNames': recipientNames,
        'deliveredCount': deliveredCount,
        'failedCount': failedCount,
      };

  factory BesideHistoryItem.fromJson(Map<String, dynamic> json) => BesideHistoryItem(
        id: json['id'] as String? ?? BesideId.generate('hist'),
        type: json['type'] == 'text' ? HistoryType.text : HistoryType.file,
        isOutgoing: json['isOutgoing'] as bool? ?? false,
        peerName: json['peerName'] as String? ?? 'Peer Device',
        peerFingerprint: json['peerFingerprint'] as String? ?? '',
        title: json['title'] as String? ?? '',
        content: json['content'] as String?,
        filePath: json['filePath'] as String?,
        isFolder: json['isFolder'] as bool? ?? false,
        fileList: (json['fileList'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
        isSuccess: json['isSuccess'] as bool? ?? true,
        error: json['error'] as String?,
        timestamp: json['timestamp'] != null
            ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
            : DateTime.now(),
        sessionId: json['sessionId'] as String?,
        recipientNames: (json['recipientNames'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        deliveredCount: (json['deliveredCount'] as num?)?.toInt() ?? 0,
        failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
      );
}
