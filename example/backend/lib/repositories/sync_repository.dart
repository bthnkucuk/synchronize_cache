import 'package:demo_backend/models/sync_record.dart';
import 'package:demo_backend/utils/server_clock.dart';

/// Represents the result of an update/delete operation.
sealed class OperationResult<T extends SyncRecord> {}

/// Operation succeeded.
///
/// [record] is the stored row. It is `null` only for a delete that was
/// already applied by an earlier request with the same idempotency key.
class OperationSuccess<T extends SyncRecord> extends OperationResult<T> {
  OperationSuccess(this.record);
  final T? record;
}

/// Operation failed due to conflict; [current] is what the server holds.
class OperationConflict<T extends SyncRecord> extends OperationResult<T> {
  OperationConflict(this.current);
  final T current;
}

/// Operation failed because entity not found — or because it belongs to
/// another user, which a caller must not be able to tell apart.
class OperationNotFound<T extends SyncRecord> extends OperationResult<T> {}

/// Called after a write actually changed a record.
///
/// The repository knows nothing about WebSockets; the middleware wires this
/// to `ChangeHub.recordChanged` so every write — a client push, a delete or
/// one of the `/simulate/*` endpoints — wakes the other connected apps.
/// [device] is the device that wrote the stored version
/// (`SyncRecord.deviceId`), `null` when nobody said.
typedef RecordChanged = void Function({
  required String kind,
  required String id,
  required String userId,
  required DateTime at,
  String? device,
});

/// In-memory store for one synced kind, with conflict detection.
///
/// Written once and reused by [todos] and [notes]: the sync contract (version
/// check, idempotency, soft delete, `(updated_at, id)` paging) is identical
/// for every kind, only the record type differs.
///
/// Every record belongs to one user ([SyncRecord.userId]). Records are keyed
/// by id alone — ids are client-generated UUIDs — and every operation made
/// for a user treats another user's record as if it did not exist: a pull
/// never returns it, and a read, a write or a delete of it is
/// [OperationNotFound], exactly like an id nobody ever used.
class SyncRepository<T extends SyncRecord> {
  SyncRepository({required this.kind, required this.tombstone, this.onChanged});

  /// The wire name of this kind (`todos`, `notes`), used in change frames.
  final String kind;

  /// Turns a record into its soft-deleted version, stamped at the given time
  /// and with the device that deleted it (`null` when it did not say).
  ///
  /// The only thing this class cannot do generically: a tombstone is still a
  /// record of its kind, so the kind has to build it.
  final T Function(T record, DateTime at, String? deviceId) tombstone;

  /// Notified after every write that changed something. Optional so tests can
  /// use a repository without a live change feed.
  final RecordChanged? onChanged;

  final Map<String, T> _records = {};

  /// Keys already applied, per user: `userId` + NUL + key. A key replayed by
  /// somebody else is a different request.
  final Set<String> _processedIdempotencyKeys = {};

  /// Maximum number of idempotency keys to retain (prevents memory leak).
  static const _maxIdempotencyKeys = 1000;

  static String _scopedKey(String userId, String key) => '$userId\u0000$key';

  /// Adds an idempotency key and cleans up if over limit.
  void _addIdempotencyKey(String userId, String key) {
    final scoped = _scopedKey(userId, key);
    _processedIdempotencyKeys.add(scoped);
    if (_processedIdempotencyKeys.length > _maxIdempotencyKeys) {
      // Simple cleanup: clear all when over limit (acceptable for demo)
      _processedIdempotencyKeys.clear();
      _processedIdempotencyKeys.add(scoped);
    }
  }

  void _announce(T record) {
    onChanged?.call(
      kind: kind,
      id: record.id,
      userId: record.userId,
      at: record.updatedAt,
      device: record.deviceId,
    );
  }

  /// Lists [userId]'s records in `(updated_at, id)` order, with optional
  /// pagination.
  ///
  /// [pageToken] is the id of the last record of the previous page, and the
  /// page starts right after that record in the same order — a keyset over
  /// the user's own records. A token that names none of them (another
  /// user's id, a record that is gone) starts from the top, which is what a
  /// client that sent a stale token needs.
  ///
  /// [afterId] is the sync client's cursor beside [updatedSince]: the id of
  /// the last record it stored, whose `updated_at` is [updatedSince]. With
  /// it the page starts at `(updated_at, id)` after that record, so records
  /// written in the same millisecond as the last one of a page are served
  /// by the next page instead of being skipped for good. Without it,
  /// [updatedSince] alone is exclusive.
  ///
  /// With [includeDeleted] the soft-deleted records are part of the result,
  /// as tombstones (`deleted_at` set). A sync client needs them: they are the
  /// only way it learns that another device deleted something.
  List<T> list({
    required String userId,
    DateTime? updatedSince,
    int limit = 500,
    String? pageToken,
    String? afterId,
    bool includeDeleted = false,
  }) {
    var records = _records.values.where(
      (r) => r.userId == userId && (includeDeleted || r.deletedAt == null),
    );

    if (updatedSince != null) {
      records = records.where(
        (r) =>
            r.updatedAt.isAfter(updatedSince) ||
            (afterId != null &&
                r.updatedAt.isAtSameMomentAs(updatedSince) &&
                r.id.compareTo(afterId) > 0),
      );
    }

    var sorted = records.toList()
      ..sort((a, b) {
        final cmp = a.updatedAt.compareTo(b.updatedAt);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

    if (pageToken != null) {
      final idx = sorted.indexWhere((r) => r.id == pageToken);
      if (idx != -1) {
        sorted = sorted.sublist(idx + 1);
      }
    }

    if (sorted.length > limit) {
      return sorted.sublist(0, limit);
    }
    return sorted;
  }

  /// The record stored under [id], whoever it belongs to — for the test
  /// hooks, which act on a record they are pointed at. Requests made for a
  /// user go through [find].
  T? get(String id) => _records[id];

  /// [userId]'s record [id], or `null` when there is none — also when [id]
  /// belongs to another user.
  T? find(String id, {required String userId}) {
    final record = _records[id];
    return record?.userId == userId ? record : null;
  }

  /// Stores [record] as its owner's, replacing their earlier version.
  ///
  /// [OperationNotFound] when the id is taken by another user's record: a
  /// client cannot create a record over somebody else's.
  OperationResult<T> create(T record) {
    final current = _records[record.id];
    if (current != null && current.userId != record.userId) {
      return OperationNotFound<T>();
    }
    _records[record.id] = record;
    _announce(record);
    return OperationSuccess<T>(record);
  }

  /// Updates a record with conflict detection, for the user [updated]
  /// belongs to.
  ///
  /// If [baseUpdatedAt] is provided, checks that current.updatedAt matches.
  /// Returns [OperationConflict] if there's a mismatch.
  /// With [onlyIfNew] — a creation, sent with `If-None-Match: *` — a live
  /// record under [id] is an [OperationConflict] with that record: another
  /// device created it, and it is not written over. A tombstone is not live.
  /// A key that was applied already is answered first, so a creation sent
  /// again after it went through is no conflict with itself.
  /// If [forceUpdate] is true, skips both checks.
  /// A record under [id] that belongs to another user is
  /// [OperationNotFound] — a client cannot write for somebody else.
  OperationResult<T> update(
    String id,
    T updated, {
    DateTime? baseUpdatedAt,
    bool forceUpdate = false,
    bool onlyIfNew = false,
    String? idempotencyKey,
  }) {
    final userId = updated.userId;
    final stored = _records[id];
    if (stored != null && stored.userId != userId) {
      return OperationNotFound<T>();
    }

    if (idempotencyKey != null &&
        _processedIdempotencyKeys.contains(
          _scopedKey(userId, idempotencyKey),
        )) {
      return stored != null
          ? OperationSuccess<T>(stored)
          : OperationNotFound<T>();
    }

    final current = stored;
    if (onlyIfNew &&
        !forceUpdate &&
        current != null &&
        current.deletedAt == null) {
      return OperationConflict<T>(current);
    }
    if (current == null) {
      _records[id] = updated;
      if (idempotencyKey != null) {
        _addIdempotencyKey(userId, idempotencyKey);
      }
      _announce(updated);
      return OperationSuccess<T>(updated);
    }

    if (!forceUpdate && baseUpdatedAt != null) {
      if (current.updatedAt != baseUpdatedAt) {
        return OperationConflict<T>(current);
      }
    }

    _records[id] = updated;
    if (idempotencyKey != null) {
      _addIdempotencyKey(userId, idempotencyKey);
    }
    _announce(updated);
    return OperationSuccess<T>(updated);
  }

  /// Soft-deletes [userId]'s record [id] with conflict detection; the
  /// tombstone names [deviceId] as the device that deleted it.
  ///
  /// If [baseUpdatedAt] is provided, checks that current.updatedAt matches.
  /// Returns [OperationConflict] if there's a mismatch.
  /// If [forceDelete] is true, skips conflict check.
  /// Another user's record is [OperationNotFound], like a missing one.
  OperationResult<T> delete(
    String id, {
    required String userId,
    DateTime? baseUpdatedAt,
    bool forceDelete = false,
    String? idempotencyKey,
    String? deviceId,
  }) {
    if (idempotencyKey != null &&
        _processedIdempotencyKeys.contains(
          _scopedKey(userId, idempotencyKey),
        )) {
      return OperationSuccess<T>(null);
    }

    final current = find(id, userId: userId);
    if (current == null) {
      return OperationNotFound<T>();
    }

    if (!forceDelete && baseUpdatedAt != null) {
      if (current.updatedAt != baseUpdatedAt) {
        return OperationConflict<T>(current);
      }
    }

    final deleted = tombstone(current, serverNow(), deviceId);
    _records[id] = deleted;
    if (idempotencyKey != null) {
      _addIdempotencyKey(userId, idempotencyKey);
    }
    _announce(deleted);
    return OperationSuccess<T>(deleted);
  }

  /// Checks if [userId] already had an idempotency key processed.
  bool isIdempotencyKeyProcessed(String key, {required String userId}) {
    return _processedIdempotencyKeys.contains(_scopedKey(userId, key));
  }

  /// Forgets [userId]'s tombstones — what a server does that keeps them
  /// only so long — and returns how many. A device whose cursor is behind
  /// them never learns of those deletes: only a full resync that clears its
  /// tables does. For `POST /simulate/purge_tombstones`.
  int purgeTombstones({required String userId}) {
    final gone = [
      for (final record in _records.values)
        if (record.userId == userId && record.deletedAt != null) record.id,
    ];
    gone.forEach(_records.remove);
    return gone.length;
  }

  /// Removes every record of [userId], tombstones included, and the
  /// idempotency keys of their requests, and returns what was removed.
  /// Nobody else's records are touched. For `POST /reset`.
  ///
  /// Nothing is announced: see `routes/reset.dart`.
  List<T> clearUser(String userId) {
    final removed = [
      for (final record in _records.values)
        if (record.userId == userId) record,
    ];
    for (final record in removed) {
      _records.remove(record.id);
    }
    final prefix = _scopedKey(userId, '');
    _processedIdempotencyKeys.removeWhere((key) => key.startsWith(prefix));
    return removed;
  }

  /// Clears all data, every user's (for tests).
  void clear() {
    _records.clear();
    _processedIdempotencyKeys.clear();
  }
}
