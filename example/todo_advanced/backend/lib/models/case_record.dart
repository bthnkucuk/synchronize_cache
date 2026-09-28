import 'package:todo_advanced_backend/models/sync_record.dart';

/// A record of one of the conflict-strategy cases' kinds — `tags`,
/// `preferences`, `progress`, `counters` — kept as the JSON its client sent
/// ([fields]), under the fields every synced record has.
///
/// The cases exist for what the *client* does when two devices change the
/// same record: one kind per conflict strategy. The server's part is the
/// same for all of them, and the same as for `todos`: the version check
/// that answers `409`, the tombstone, the paging. So their records need no
/// model of their own here — only the few checks [validateCaseRecord] makes.
class CaseRecord implements SyncRecord {
  CaseRecord({
    required this.id,
    required this.userId,
    required this.fields,
    required this.updatedAt,
    this.deletedAt,
    this.deviceId,
  });

  /// The fields the server owns, which a client's body never sets.
  static const serverFields = {
    'id',
    'user_id',
    'device_id',
    'updated_at',
    'deleted_at',
    'deleted_at_local',
    'created_at',
    '_baseUpdatedAt',
  };

  @override
  final String id;
  @override
  final String userId;

  /// The record's own fields, as its client sent them.
  final Map<String, dynamic> fields;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;
  @override
  final String? deviceId;

  @override
  Map<String, dynamic> toJson() => {
    ...fields,
    'id': id,
    'user_id': userId,
    'device_id': deviceId,
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
  };

  CaseRecord copyWith({
    Map<String, dynamic>? fields,
    DateTime? updatedAt,
    DateTime? deletedAt,
    String? deviceId,
  }) => CaseRecord(
    id: id,
    // Not a parameter: a copy never changes hands.
    userId: userId,
    fields: fields ?? this.fields,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    deviceId: deviceId ?? this.deviceId,
  );
}
