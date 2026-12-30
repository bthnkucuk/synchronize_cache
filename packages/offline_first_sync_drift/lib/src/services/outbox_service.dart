import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';

/// Service for working with the outbox queue.
@immutable
final class const OutboxService(final SyncDatabaseMixin _db) {
  /// Add operation to the send queue.
  Future<void> enqueue(Op op) async {
    try {
      await _db.enqueue(op);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Add [op] to the send queue, folded into the operation already queued
  /// for the same row when that one can still take it; returns the id of the
  /// operation that holds the change. See
  /// [SyncDatabaseMixin.enqueueCoalescing].
  Future<String> enqueueCoalescing(Op op) async {
    try {
      return await _db.enqueueCoalescing(op);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Records that the operations [opIds] are being handed to a transport, so
  /// that no edit is folded into them any more. See
  /// [SyncDatabaseMixin.markOutboxTaken].
  Future<void> markTaken(Iterable<String> opIds, {DateTime? at}) async {
    try {
      await _db.markOutboxTaken(opIds, at: at);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Writes down that the operation [opId] ran into a conflict with the
  /// server's row, so that it is known across restarts. See
  /// [SyncDatabaseMixin.recordOutboxConflict].
  Future<void> recordConflict(
    String opId, {
    required Map<String, Object?> serverData,
    required DateTime serverTimestamp,
    String? serverVersion,
    DateTime? at,
  }) async {
    try {
      await _db.recordOutboxConflict(
        opId,
        serverData: serverData,
        serverTimestamp: serverTimestamp,
        serverVersion: serverVersion,
        at: at,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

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
  }) async {
    try {
      return await _db.takeOutbox(
        limit: limit,
        kinds: kinds,
        maxTryCountExclusive: maxTryCountExclusive,
        firstPerEntity: firstPerEntity,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Re-base the queued ops of one entity onto the version the server just
  /// reported. See [SyncDatabaseMixin.rebaseOutboxOps].
  Future<void> rebase({
    required String kind,
    required String entityId,
    required DateTime serverVersion,
  }) async {
    try {
      await _db.rebaseOutboxOps(
        kind: kind,
        entityId: entityId,
        serverVersion: serverVersion,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Re-base the ops still queued for the given `(kind, entity id)`s onto the
  /// versions the server just reported, touching only entities that have any.
  /// See [SyncDatabaseMixin.rebaseQueuedOutboxOps].
  Future<void> rebaseAll(
    Map<(String, String), DateTime> serverVersions, {
    Map<(String, String), Map<String, Object?>> serverRows = const {},
  }) async {
    if (serverVersions.isEmpty && serverRows.isEmpty) return;
    try {
      await _db.rebaseQueuedOutboxOps(serverVersions, serverRows: serverRows);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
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
    try {
      return {
        for (final MapEntry(key: kind, value: ids) in idsByKind.entries)
          for (final id in await _db.queuedEntityIds(
            kind,
            ids,
            exceptOpIds: exceptOpIds,
          ))
            (kind, id),
      };
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Acknowledge sent operations (remove from queue).
  Future<void> ack(Iterable<String> opIds) async {
    if (opIds.isEmpty) return;
    try {
      await _db.ackOutbox(opIds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Purge operations older than threshold — of [kinds] when given, of
  /// every kind otherwise (this is the database's outbox: another engine's
  /// operations on it too). See [SyncDatabaseMixin.purgeOutboxOlderThan].
  Future<int> purgeOlderThan(DateTime threshold, {Set<String>? kinds}) async {
    try {
      return await _db.purgeOutboxOlderThan(threshold, kinds: kinds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Keep at most the newest [keepLatest] operations of [kind], deleting the
  /// oldest excess rows and their metadata. See
  /// [SyncDatabaseMixin.purgeOutboxExcess].
  Future<int> purgeExcess({
    required String kind,
    required int keepLatest,
  }) async {
    try {
      return await _db.purgeOutboxExcess(kind: kind, keepLatest: keepLatest);
    } on ArgumentError {
      rethrow;
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Check whether queue contains operations.
  Future<bool> hasOperations({Set<String>? kinds}) async {
    final ops = await take(limit: 1, kinds: kinds);
    return ops.isNotEmpty;
  }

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
  Future<void> incrementTryCount(Iterable<String> opIds) async {
    try {
      await _db.incrementOutboxTryCount(opIds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Record per-operation failures: increments tryCount and stores metadata.
  ///
  /// Pass `countAttempts: false` for failures that are not the operation's
  /// fault; see [SyncDatabaseMixin.recordOutboxFailures].
  Future<void> recordFailures(
    Map<String, String> errors, {
    DateTime? triedAt,
    bool countAttempts = true,
  }) async {
    try {
      await _db.recordOutboxFailures(
        errors,
        triedAt: triedAt,
        countAttempts: countAttempts,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Same as [recordFailures], for callers that already hold a database
  /// transaction so no nested `SAVEPOINT` is opened.
  @internal
  Future<void> recordFailuresInTransaction(
    Map<String, String> errors, {
    DateTime? triedAt,
    bool countAttempts = true,
  }) async {
    try {
      await _db.recordOutboxFailuresInTransaction(
        errors,
        triedAt: triedAt,
        countAttempts: countAttempts,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Reset try count for operations.
  Future<void> resetTryCount(Iterable<String> opIds) async {
    try {
      await _db.resetOutboxTryCount(opIds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Gives every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — a new retry budget, in one statement; returns how many
  /// there were. See [SyncDatabaseMixin.resetStuckOutbox].
  Future<int> resetStuck({required int minTryCount, Set<String>? kinds}) async {
    try {
      return await _db.resetStuckOutbox(minTryCount: minTryCount, kinds: kinds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Deletes every operation with at least [minTryCount] attempts — of [kinds]
  /// when given — along with its metadata in one transaction. See
  /// [SyncDatabaseMixin.deleteStuckOutbox].
  Future<int> deleteStuck({
    required int minTryCount,
    Set<String>? kinds,
  }) async {
    try {
      return await _db.deleteStuckOutbox(
        minTryCount: minTryCount,
        kinds: kinds,
      );
    } on ArgumentError {
      rethrow;
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Operations with at least [minTryCount] attempts — of [kinds] when given
  /// — oldest first: all of them, or with [limit] the oldest [limit].
  Future<List<Op>> getStuck({
    required int minTryCount,
    int? limit,
    Set<String>? kinds,
  }) async {
    try {
      return await _db.getStuckOutbox(
        minTryCount: minTryCount,
        limit: limit,
        kinds: kinds,
      );
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Count operations treated as stuck.
  Future<int> countStuck({required int minTryCount, Set<String>? kinds}) async {
    try {
      return await _db.countStuckOutbox(minTryCount: minTryCount, kinds: kinds);
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }
}
