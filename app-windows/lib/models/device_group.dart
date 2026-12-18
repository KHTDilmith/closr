import 'package:flutter/foundation.dart';

class DeviceGroup {
  final String id;
  final String name;
  final String iconName;
  final List<String> peerFingerprints;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DeviceGroup({
    required this.id,
    required this.name,
    this.iconName = 'group',
    required this.peerFingerprints,
    required this.createdAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? createdAt;

  /// Alias for peerFingerprints per specification
  List<String> get memberFingerprints => peerFingerprints;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'iconName': iconName,
        'peerFingerprints': peerFingerprints,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory DeviceGroup.fromJson(Map<String, dynamic> json) {
    final created = DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now();
    final updated = DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? created;
    final fps = (json['memberFingerprints'] as List<dynamic>?) ??
        (json['peerFingerprints'] as List<dynamic>?);
    return DeviceGroup(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Unnamed Group',
      iconName: json['iconName'] as String? ?? 'group',
      peerFingerprints: fps?.map((e) => e.toString()).toList() ?? const [],
      createdAt: created,
      updatedAt: updated,
    );
  }

  DeviceGroup copyWith({
    String? name,
    String? iconName,
    List<String>? peerFingerprints,
    DateTime? updatedAt,
  }) {
    return DeviceGroup(
      id: id,
      name: name ?? this.name,
      iconName: iconName ?? this.iconName,
      peerFingerprints: peerFingerprints ?? this.peerFingerprints,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceGroup &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          iconName == other.iconName &&
          listEquals(peerFingerprints, other.peerFingerprints);

  @override
  int get hashCode => Object.hash(id, name, iconName, Object.hashAll(peerFingerprints));
}
