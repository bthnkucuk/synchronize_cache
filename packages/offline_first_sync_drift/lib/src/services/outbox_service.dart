import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';

/// Service for working with the outbox queue.
@immutable
final class const OutboxService(final SyncDatabaseMixin _db) {
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on ArgumentError {
      rethrow;
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Add operation to the send queue.
  Future<void> enqueue(Op op) => _guard(() => _db.enqueue(op));

  /// Add [op] to the send queue, folded into the operation already queued
  /// for the same row when that one can still take it; returns the id of the
  /// operation that holds the change. See
  /// [SyncDatabaseMixin.enqueueCoalescing].
  Future<String> enqueueCoalescing(Op op) =>
      _guard(() => _db.enqueueCoalescing(op));

  /// Records that the operations [opIds] are being handed to a transport, so
  /// that no edit is folded into them any more. See
  /// [SyncDatabaseMixin.markOutboxTaken].
  Future<void> markTaken(Iterable<String> opIds, {DateTime? at}) =>
      _guard(() => _db.markOutboxTaken(opIds, at: at));

  /// Writes down that the operation [opId] ran into a conflict with the
  /// server's row, so that it is known across restarts. See
  /// [SyncDatabaseMixin.recordOutboxConflict].
  Future<void> recordConflict(
    String opId, {
    required Map<String, Object?> serverData,
    required DateTime serverTimestamp,
    String? serverVersion,
    DateTime? at,
  }) => _guard(
    () => _db.recordOutboxConflict(
      opId,
      serverData: serverData,
      serverTimestamp: serverTimestamp,
      serverVersion: serverVersion,
      at: at,
    ),
  );

  /// Get operations from queue for sending.
  ///
  /// If [kinds] is provided, only operations for those kinds are returned.
  /// With [firstPerEntity], only the first operation of each row: see
  /// [SyncDatabaseMixin.takeOutbox].
  Future<List<Op>> take({
    int limit = 100,
    Set<String>? kinds,
    int? maxTryCountExclusive,
    bool firstPerEntity = false,
  }) => _guard(
    () => _db.takeOutbox(
      limit: limit,
      kinds: kinds,
      maxTryCountExclusive: maxTryCountExclusive,
      firstPerEntity: firstPerEntity,
    ),
  );

  /// Re-base the queued ops of one entity onto the version the server just
  /// reported. See [SyncDatabaseMixin.rebaseOutboxOps].
  Future<void> rebase({
    required String kind,
    required String entityId,
    required DateTime serverVersion,
  }) => _guard(
    () => _db.rebaseOutboxOps(
      kind: kind,
      entityId: entityId,
      serverVersion: serverVersion,
    ),
  );

  /// Re-base the ops still queued for the given `(kind, entity id)`s onto the
  /// versions the server just reported, touching only entities that have any.
  /// See [SyncDatabaseMixin.rebaseQueuedOutboxOps].
  Future<void> rebaseAll(
    Map<(String, String), DateTime> serverVersions, {
    Map<(String, String), Map<String, Object?>> serverRows = const {},
  }) async {
    if (serverVersions.isEmpty && serverRows.isEmpty) return;
    await _guard(
      () => _db.rebaseQueuedOutboxOps(serverVersions, serverRows: serverRows),
    );
  }

  /// The `(kind, entity id)`s among [rows] that have operations queued,
  /// apart from the operations [exceptOpIds]; one lookup per kind. See
  /// [SyncDatabaseMixin.queuedEntityIds].
  Future<Set<(String, String)>> queued(
    Iterable<(String, String)> rows, {
    Iterable<String> exceptOpIds = const [],
  }) async {
    final idsByKind = <String, Set<String>>{};
    for (final (kind, id) in rows) {
      (idsByKind[kind] ??= {}).add(id);
    }
    if (idsByKind.isEmpty) return const {};
    return _guard(
      () async => {
        for (final MapEntry(key: kind, value: ids) in idsByKind.entries)
          for (final id in await _db.queuedEntityIds(
            kind,
            ids,
            exceptOpIds: exceptOpIds,
          ))
            (kind, id),
      },
    );
  }

  /// Acknowledge sent operations (remove from queue).
  Future<void> ack(Iterable<String> opIds) async {
    if (opIds.isEmpty) return;
    await _guard(() => _db.ackOutbox(opIds));
  }

  /// Purge operations older than threshold — of [kinds] when given, of
  /// every kind otherwise (this is the database's outbox: another engine's
  /// operations on it too). See [SyncDatabaseMixin.purgeOutboxOlderThan].
  Future<int> purgeOlderThan(DateTime threshold, {Set<String>? kinds}) =>
      _guard(() => _db.purgeOutboxOlderThan(threshold, kinds: kinds));

  /// Keep at most the newest [keepLatest] operations of [kind], deleting the
  /// oldest excess rows and their metadata. See
  /// [SyncDatabaseMixin.purgeOutboxExcess].
  Future<int> purgeExcess({required String kind, required int keepLatest}) =>
      _guard(() => _db.purgeOutboxExcess(kind: kind, keepLatest: keepLatest));

  /// Check whether queue contains operations.
  Future<bool> hasOperations({Set<String>? kinds}) =>
      _guard(() => _db.hasOutboxOperations(kinds: kinds));

  /// Reactive stream of pending operations count.
  Stream<int> watchPendingCount({
    Set<String>? kinds,
    int? maxTryCountExclusive,
  }) => _db.watchOutboxCount(
    kinds: kinds,
    maxTryCountExclusive: maxTryCountExclusive,
  );

  /// Reactive stream indicating whether pending operations exist.
  Stream<bool> watchHasOperations({
    Set<String>? kinds,
    int? maxTryCountExclusive,
  }) => watchPendingCount(
    kinds: kinds,
    maxTryCountExclusive: maxTryCountExclusive,
  ).map((count) => count > 0);

  /// Increment try count for operations.
  Future<void> incrementTryCount(Iterable<String> opIds) =>
      _guard(() => _db.incrementOutboxTryCount(opIds));

  /// Record per-operation failures: increments tryCount and stores metadata.
  ///
  /// Pass `countAttempts: false` for failures that are not the operation's
  /// fault; see [SyncDatabaseMixin.recordOutboxFailures].
  Future<void> recordFailures(
    Map<String, String> errors, {
    DateTime? triedAt,
    bool countAttempts = true,
  }) => _guard(
    () => _db.recordOutboxFailures(
      errors,
      triedAt: triedAt,
      countAttempts: countAttempts,
    ),
  );

  /// Same as [recordFailures], for callers that already hold a database
  /// transaction so no nested `SAVEPOINT` is opened.
  @internal
  Future<void> recordFailuresInTransaction(
    Map<String, String> errors, {
    DateTime? triedAt,
    bool countAttempts = true,
  }) => _guard(
    () => _db.recordOutboxFailuresInTransaction(
      errors,
      triedAt: triedAt,
      countAttempts: countAttempts,
    ),
  );

  /// Reset try count for operations.
  Future<void> resetTryCount(Iterable<String> opIds) =>
      _guard(() => _db.resetOutboxTryCount(opIds));

  /// Gives every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — a new retry budget, in one statement; returns how many
  /// there were. See [SyncDatabaseMixin.resetStuckOutbox].
  Future<int> resetStuck({required int minTryCount, Set<String>? kinds}) =>
      _guard(
        () => _db.resetStuckOutbox(minTryCount: minTryCount, kinds: kinds),
      );

  /// Deletes every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — along with its metadata in one transaction. See
  /// [SyncDatabaseMixin.deleteStuckOutbox].
  Future<int> deleteStuck({required int minTryCount, Set<String>? kinds}) =>
      _guard(
        () => _db.deleteStuckOutbox(minTryCount: minTryCount, kinds: kinds),
      );

  /// Operations with at least [minTryCount] attempts — of [kinds] when given
  /// — oldest first: all of them, or with [limit] the oldest [limit].
  Future<List<Op>> getStuck({
    required int minTryCount,
    int? limit,
    Set<String>? kinds,
  }) => _guard(
    () => _db.getStuckOutbox(
      minTryCount: minTryCount,
      limit: limit,
      kinds: kinds,
    ),
  );

  /// Count stuck operations with tryCount >= [minTryCount].
  Future<int> countStuck({required int minTryCount, Set<String>? kinds}) =>
      _guard(
        () => _db.countStuckOutbox(minTryCount: minTryCount, kinds: kinds),
      );
}
