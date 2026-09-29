import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Result of conflict resolution.
final class ConflictResolutionResult {
  const ConflictResolutionResult({
    required this.resolved,
    this.resultData,
    this.serverData,
    this.resolution,
    this.alreadyOnServer = false,
  });

  /// Whether the conflict settled itself because the server had what the
  /// operation would send already — see
  /// [ConflictResolvedEvent.alreadyOnServer].
  final bool alreadyOnServer;

  /// Whether the conflict was resolved.
  final bool resolved;

  /// The resolution that was applied — the strategy's, or the resolver's
  /// answer. With [resolved] false it tells a decision that is still
  /// pending ([DeferResolution]) from one that was made and could not be
  /// pushed. Null for a result made by hand.
  final ConflictResolution? resolution;

  /// Data after resolution.
  final Map<String, Object?>? resultData;

  /// The entity as the server holds it after the resolution, when known: the
  /// server's row for `AcceptServer`, the row returned by the force push
  /// otherwise. Its `updated_at` is the version later ops must be based on.
  final Map<String, Object?>? serverData;
}

/// Service for sync conflict resolution.
@immutable
class ConflictService<DB extends GeneratedDatabase> {
  const ConflictService({
    required this._db,
    required this._transport,
    required this._tables,
    required this._config,
    required this._tableConflictConfigs,
    required this._events,
  });

  final DB _db;
  final TransportAdapter _transport;
  final Map<String, SyncableTable<dynamic>> _tables;
  final SyncConfig _config;
  final Map<String, TableConflictConfig> _tableConflictConfigs;
  final StreamController<SyncEvent> _events;

  /// Resolve conflict for an operation.
  ///
  /// [runId] is the run the conflict was met in, for the events that report
  /// a failure on the way ([SyncErrorEvent.runId]).
  Future<ConflictResolutionResult> resolve(
    Op op,
    PushConflict serverConflict, {
    int? runId,
  }) async {
    final tableConfig = _tableConflictConfigs[op.kind];
    final strategy = tableConfig?.strategy ?? _config.conflictStrategy;

    final localData = op is UpsertOp ? op.payloadJson : <String, Object?>{};
    final changedFields = op is UpsertOp ? op.changedFields : null;

    final conflict = Conflict(
      kind: op.kind,
      entityId: op.id,
      opId: op.opId,
      localData: localData,
      serverData: serverConflict.serverData,
      localTimestamp: op.localTimestamp,
      serverTimestamp: serverConflict.serverTimestamp,
      serverVersion: serverConflict.serverVersion,
      changedFields: changedFields,
      operationType: op is DeleteOp ? OpType.delete : OpType.upsert,
    );

    _events.emit(ConflictDetectedEvent(conflict: conflict, strategy: strategy));

    // Nothing to decide when the server has what this operation would send:
    // two devices made the same edit (QA N22 — two windows set a todo "done:
    // no", and the dialog asked with nothing changed anywhere), or deleted
    // the same row. Whatever the strategy, the outcome is the server's row.
    if (_alreadyOnServer(op, conflict)) {
      return _settleAlreadyOnServer(op, conflict);
    }

    // A delete carries no local data, so there is nothing to merge: the only
    // choices are to delete anyway or to keep what the other side wrote. The
    // merging strategies exist to lose nothing, so the edit survives and the
    // delete is dropped. They used to answer `AcceptMerged`, which cannot be
    // pushed for a delete: the op was reported unresolved, never counted as
    // an attempt, and retried by every sync forever — under `autoPreserve`,
    // the default.
    final resolution = op is DeleteOp && _merges(strategy)
        ? const AcceptServer()
        : await _determineResolution(conflict, strategy, tableConfig);

    return _applyResolution(op, conflict, resolution, runId: runId);
  }

  /// The fields of a row that are the sync's own rather than the record's:
  /// which row it is and which version — [SyncConfig.stampFields] adds the
  /// app's own stamps (the device that wrote it, say).
  static const _versionFields = {
    ...SyncFields.idFields,
    SyncFields.updatedAt,
    SyncFields.updatedAtSnake,
    SyncFields.createdAt,
    SyncFields.createdAtSnake,
  };

  /// Whether the server has what [op] would send already: a delete of a row
  /// that is a tombstone there, or an upsert of a row that is not, every
  /// field of which it changed — every field of its row, when it names none
  /// — holding the same value there, the version and the stamps apart.
  ///
  /// A field the server changed and the operation did not is no reason to
  /// ask: the operation has nothing to say about it, and the server's value
  /// is what a pull would bring. What cannot be told apart is a field both
  /// changed to different values — without the version the operation was
  /// based on, "the server changed it" and "only this device did" look the
  /// same — so any field the operation changed that differs is a conflict,
  /// as before.
  bool _alreadyOnServer(Op op, Conflict conflict) {
    if (op is DeleteOp) return conflict.isServerDeleted;
    // Edited here, deleted there: a question whatever the fields say.
    if (conflict.isServerDeleted) return false;
    final local = conflict.localData;
    final server = conflict.serverData;
    for (final field in conflict.changedFields ?? local.keys) {
      if (_versionFields.contains(field) ||
          _config.stampFields.contains(field)) {
        continue;
      }
      if (!ConflictUtils.sameValue(field, local[field], server[field])) {
        return false;
      }
    }
    return true;
  }

  /// Settles a conflict [_alreadyOnServer] found nothing to decide in: the
  /// row becomes the server's — unless newer operations of it are queued,
  /// which carry the server's row from now on (the push re-bases them) —
  /// and nothing is sent.
  Future<ConflictResolutionResult> _settleAlreadyOnServer(
    Op op,
    Conflict conflict,
  ) async {
    await _writeServerRow(op, conflict.serverData);
    _events.emit(
      ConflictResolvedEvent(
        conflict: conflict,
        resolution: const AcceptServer(),
        resultData: conflict.serverData,
        alreadyOnServer: true,
      ),
    );
    return ConflictResolutionResult(
      resolved: true,
      resultData: conflict.serverData,
      serverData: conflict.serverData,
      resolution: const AcceptServer(),
      alreadyOnServer: true,
    );
  }

  bool _merges(ConflictStrategy strategy) =>
      strategy == ConflictStrategy.merge ||
      strategy == ConflictStrategy.autoPreserve;

  Future<ConflictResolution> _determineResolution(
    Conflict conflict,
    ConflictStrategy strategy,
    TableConflictConfig? tableConfig,
  ) async {
    switch (strategy) {
      case ConflictStrategy.serverWins:
        return const AcceptServer();

      case ConflictStrategy.clientWins:
        return const AcceptClient();

      case ConflictStrategy.lastWriteWins:
        final (local, server) = _lastWriteTimes(
          conflict,
          tableConfig?.timestampField,
        );
        if (local.isAfter(server)) return const AcceptClient();
        return const AcceptServer();

      case ConflictStrategy.merge:
        final mergeFunc =
            tableConfig?.mergeFunction ??
            _config.mergeFunction ??
            ConflictUtils.defaultMerge;
        final merged = mergeFunc(conflict.localData, conflict.serverData);
        return AcceptMerged(merged);

      case ConflictStrategy.manual:
        final resolver = tableConfig?.resolver ?? _config.conflictResolver;
        if (resolver == null) {
          _events.emit(
            ConflictUnresolvedEvent(
              conflict: conflict,
              reason: 'No conflict resolver provided for manual strategy',
            ),
          );
          return const DeferResolution();
        }
        return resolver(conflict);

      case ConflictStrategy.autoPreserve:
        final mergeResult = ConflictUtils.preservingMerge(
          conflict.localData,
          conflict.serverData,
          changedFields: conflict.changedFields,
        );

        // Announced with the others, by `_applyResolution`.
        return AcceptMerged(
          mergeResult.data,
          mergeInfo: MergeInfo(
            localFields: mergeResult.localFields,
            serverFields: mergeResult.serverFields,
          ),
        );
    }
  }

  /// The two times that decide lastWriteWins: the values of [field] in the
  /// two records when it names one both carry readably, else the time the
  /// operation was queued and the server's version.
  (DateTime, DateTime) _lastWriteTimes(Conflict conflict, String? field) {
    if (field != null) {
      final local = _timeOf(conflict.localData[field]);
      final server = _timeOf(conflict.serverData[field]);
      if (local != null && server != null) return (local, server);
    }
    return (conflict.localTimestamp, conflict.serverTimestamp);
  }

  static DateTime? _timeOf(Object? value) {
    if (value == null) return null;
    try {
      return parseServerTimestamp(value);
    } on FormatException {
      return null;
    }
  }

  Future<ConflictResolutionResult> _applyResolution(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    int? runId,
  }) async {
    switch (resolution) {
      case AcceptServer():
        await _writeServerRow(op, conflict.serverData);
        _events.emit(
          ConflictResolvedEvent(
            conflict: conflict,
            resolution: resolution,
            resultData: conflict.serverData,
          ),
        );
        return ConflictResolutionResult(
          resolved: true,
          resultData: conflict.serverData,
          serverData: conflict.serverData,
          resolution: resolution,
        );

      case AcceptClient():
        final pushed = await _forcePushOp(op);
        final success = pushed != null;
        if (success) {
          _events.emit(
            ConflictResolvedEvent(
              conflict: conflict,
              resolution: resolution,
              resultData: conflict.localData,
            ),
          );
        } else {
          _events.emit(
            ConflictUnresolvedEvent(conflict: conflict, reason: forceFailed),
          );
        }
        return ConflictResolutionResult(
          resolved: success,
          resultData: success ? conflict.localData : null,
          serverData: pushed?.serverData,
          resolution: resolution,
        );

      case AcceptMerged(:final mergedData, :final mergeInfo):
        if (op is DeleteOp) {
          // What a manual resolver may answer for a delete: there is no
          // merged delete to push, keeping the server's version is the
          // closest thing that loses nothing.
          return _applyResolution(
            op,
            conflict,
            const AcceptServer(),
            runId: runId,
          );
        }
        // Every merge is announced, whatever made it: `autoPreserve`, the
        // `merge` strategy, a resolver. Only the first used to be.
        final info =
            mergeInfo ??
            ConflictUtils.mergeInfoOf(
              conflict.localData,
              conflict.serverData,
              mergedData,
            );
        _events.emit(
          DataMergedEvent(
            kind: conflict.kind,
            entityId: conflict.entityId,
            localFields: info.localFields,
            serverFields: info.serverFields,
            mergedData: mergedData,
          ),
        );
        final pushed = await _pushMergedData(op, mergedData);
        final success = pushed != null;
        if (success) {
          _events.emit(
            ConflictResolvedEvent(
              conflict: conflict,
              resolution: resolution,
              resultData: mergedData,
            ),
          );
        } else {
          _events.emit(
            ConflictUnresolvedEvent(conflict: conflict, reason: forceFailed),
          );
        }
        return ConflictResolutionResult(
          resolved: success,
          resultData: success ? mergedData : null,
          serverData: pushed?.serverData,
          resolution: resolution,
        );

      case DeferResolution():
        _events.emit(
          ConflictUnresolvedEvent(
            conflict: conflict,
            reason: 'Resolution deferred',
          ),
        );
        return ConflictResolutionResult(
          resolved: false,
          resolution: resolution,
        );

      case DiscardOperation():
        // The operation is dropped, and with it its effect on the row: the
        // row becomes the server's version the conflict reported. It used
        // to be left as it was — the dropped edit in a row that looked
        // synced — trusting a later pull to bring the server's version; a
        // pull leaves a row with operations queued alone, so one that ran
        // while this one waited would not bring it again.
        (Object, StackTrace)? unrestored;
        try {
          await _writeServerRow(op, conflict.serverData);
        } on Object catch (e, st) {
          // Not a record this app can read: the operation is dropped as
          // asked all the same, and the app is told.
          unrestored = (e, st);
        }
        if (unrestored case (final error, final stackTrace)) {
          _events.emit(
            SyncErrorEvent.of(
              SyncPhase.push,
              error,
              stackTrace: stackTrace,
              runId: runId,
              kind: op.kind,
            ),
          );
        }
        _events.emit(
          ConflictResolvedEvent(conflict: conflict, resolution: resolution),
        );
        return ConflictResolutionResult(
          resolved: true,
          serverData: unrestored == null ? conflict.serverData : null,
          resolution: resolution,
        );
    }
  }

  /// Why a resolution that had to be pushed did not happen. The operation
  /// stays queued and the conflict is tried again at the next sync; without
  /// this event the app heard nothing of it, and the run's counters said
  /// only that there had been a conflict. The push also records it as the
  /// operation's `last_error`.
  @internal
  static const forceFailed =
      'The forced push of the resolution did not go through; the operation '
      'stays queued and the conflict is resolved again at the next sync.';

  /// Writes [row], the server's version of [op]'s entity, into the local
  /// table. No-op without data or for an unregistered kind.
  ///
  /// Not while operations of the row other than [op] are queued — an edit
  /// made while [op] was being pushed or resolved: a row with changes
  /// waiting shows this device's version, and the write-back of the last of
  /// them makes it the server's. They carry [row] meanwhile (the push
  /// re-bases them onto it). The check and the write are one transaction,
  /// so an edit made between them cannot be written over.
  Future<void> _writeServerRow(Op op, Map<String, Object?>? row) async {
    final tableConfig = _tables[op.kind];
    if (row == null || tableConfig == null) return;

    final insertable = tableConfig.getInsertable(tableConfig.fromJson(row));
    await _db.transaction(() async {
      final db = _db;
      if (db is SyncDatabaseMixin) {
        final waiting = await db.queuedEntityIds(
          op.kind,
          [op.id],
          exceptOpIds: [op.opId],
        );
        if (waiting.isNotEmpty) return;
      }
      await _db.into(tableConfig.table).insertOnConflictUpdate(insertable);
    });
  }

  /// Force-pushes [op]; returns the server's success, or `null` on failure.
  Future<PushSuccess?> _forcePushOp(Op op) async {
    var retries = 0;
    while (retries < _config.maxConflictRetries) {
      final result = await _transport.forcePush(op);

      if (result is PushSuccess) {
        await _writeServerRow(op, result.serverData);
        return result;
      }

      if (result is PushConflict) {
        retries++;
        if (retries < _config.maxConflictRetries) {
          await Future<void>.delayed(_config.conflictRetryDelay);
        }
        continue;
      }

      return null;
    }
    return null;
  }

  /// Force-pushes [mergedData]; returns the server's success, or `null`.
  Future<PushSuccess?> _pushMergedData(
    Op op,
    Map<String, Object?> mergedData,
  ) async {
    if (op is! UpsertOp) return null;

    final mergedOp = UpsertOp(
      opId: op.opId,
      kind: op.kind,
      id: op.id,
      localTimestamp: _config.now().toUtc(),
      payloadJson: mergedData,
    );

    var retries = 0;
    while (retries < _config.maxConflictRetries) {
      final result = await _transport.forcePush(mergedOp);

      if (result is PushSuccess) {
        // Prefer the row the server returned: it carries the version the
        // write produced. The merged data still has the version it replaced.
        await _writeServerRow(op, result.serverData ?? mergedData);
        return result;
      }

      if (result is PushConflict) {
        retries++;
        if (retries < _config.maxConflictRetries) {
          await Future<void>.delayed(_config.conflictRetryDelay);
        }
        continue;
      }

      return null;
    }
    return null;
  }
}
