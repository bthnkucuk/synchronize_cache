/// A record as this device has it and as the server sent it, compared
/// by one rule — what a run's story tells ("Already as the server has
/// it") and what its counts count (a row read again, QA round 5's CT-2).
library;

/// The fields that say where a record is in the sync, not what it holds.
const syncMetaFields = {
  'id',
  'user_id',
  'device_id',
  'updated_at',
  'deleted_at',
  'deleted_at_local',
  'created_at',
  'userId',
  'deviceId',
  'updatedAt',
  'deletedAt',
  'deletedAtLocal',
  'createdAt',
  '_baseUpdatedAt',
};

/// The ordered union of the fields of [records] that say what a record
/// holds.
List<String> contentFields(List<Map<String, Object?>> records) {
  final fields = <String>[];
  for (final record in records) {
    for (final field in record.keys) {
      if (!syncMetaFields.contains(field) && !fields.contains(field)) {
        fields.add(field);
      }
    }
  }
  return fields;
}

/// Whether [a] and [b] say the same: records field by field, numbers by
/// value, two ISO times by the instant.
bool sameValue(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      if (!b.containsKey(key) || !sameValue(value, b[key])) return false;
    }
    return true;
  }
  if (a is num && b is num) return a == b;
  if (a is String &&
      b is String &&
      _isoDate.hasMatch(a) &&
      _isoDate.hasMatch(b)) {
    final at = DateTime.tryParse(a);
    final bt = DateTime.tryParse(b);
    if (at != null && bt != null) return at.isAtSameMomentAs(bt);
  }
  return a == b;
}

final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}T');

/// Whether [pulled] is the very version of the record this device had
/// ([before]): every field that says where the record is in the sync — its
/// time above all, the device that wrote it — is the same where both carry
/// it. A full resync reads every row again; one nobody wrote since this
/// device last had it comes back as it was, where a newer version with the
/// same content is a change undone, or only its version moved (QA round
/// 6, N41).
bool sameVersion(Map<String, Object?> pulled, Map<String, Object?> before) =>
    syncMetaFields.every(
      (field) =>
          !pulled.containsKey(field) ||
          !before.containsKey(field) ||
          sameValue(before[field], pulled[field]),
    );

/// Whether a pulled row changed nothing on this device: it was here
/// ([before]), it is no tombstone, and every field the server's row
/// carries is what this device had — only those: the app's model fills a
/// missing one in (a tag's colour), which is no change (QA round 4, N33).
/// A full resync's re-read, a catch-up of a row settled with the server's
/// version.
bool unchangedByPull(
  Map<String, Object?> pulled,
  Map<String, Object?>? before,
) =>
    before != null &&
    pulled['deleted_at'] == null &&
    contentFields([pulled])
        .every((field) => sameValue(before[field], pulled[field]));
