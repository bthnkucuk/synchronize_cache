/// What every synced kind (`todos`, `notes`, …) has in common.
///
/// The sync contract only cares about four things per record: which row it
/// is ([id]), whose it is ([userId]), which version of it the server holds
/// ([updatedAt]) and whether it is a tombstone ([deletedAt]). Everything
/// else is the kind's own business. Keeping that in one interface is what lets `SyncRepository` and
/// the route helpers in `lib/api/` be written once and used by every kind.
abstract interface class const SyncRecord() {
  /// Client-generated identifier. The client picks it so a row created
  /// offline keeps the same id once it reaches the server.
  ///
  /// Unique across users: ids are UUIDs, so one id names one record, and a
  /// request for a record of another user is answered as if it did not
  /// exist.
  String get id;

  /// The user the record belongs to — always the user whose token wrote it,
  /// whatever the body said. Pulls return only the caller's records.
  String get userId;

  /// The version of this record. Clients echo it back as `_baseUpdatedAt`
  /// to say "this is what I edited"; the server compares it for equality.
  DateTime get updatedAt;

  /// Set once the record was soft-deleted. A pull still returns the record
  /// so other devices learn about the delete.
  DateTime? get deletedAt;

  /// The device that wrote this version (`device_id`): the `X-Device-Id`
  /// header of the request that stored it, else the `device_id` its body
  /// named — a tombstone the device that deleted it. `null` when nobody
  /// said. Clients show where a change came from with it; nothing here
  /// decides anything by it.
  String? get deviceId;

  /// The record on the wire, in snake_case (`updated_at`, `deleted_at`).
  Map<String, dynamic> toJson();
}
