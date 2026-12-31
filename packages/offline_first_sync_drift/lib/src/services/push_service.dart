import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/cancellation.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/own_kinds.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/services/conflict_service.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Synchronous per-run failure and environmental-retry collector used by
/// `SyncEngine`, replacing internal event-bus scraping.
@internal
final class RunFailureRecorder {
  SyncErrorInfo? firstError;
  final Set<String> retryKinds = {};
  final Map<String, Duration> notBefore = {};

  void recordError(SyncErrorInfo info) {
    firstError ??= info;
  }

  void recordOpFailure(String kind, SyncErrorInfo info) {
    firstError ??= info;
    if (info.isEnvironmental) {
      retryKinds.add(kind);
      holdBack(kind, info.retryAfter);
    }
  }

  void holdBack(String kind, Duration? after) {
    if (after == null) return;
    final held = notBefore[kind];
    if (held == null || after > held) notBefore[kind] = after;
  }
}

/// Push operation statistics.
class const PushStats({
  final int pushed = 0,
  final int conflicts = 0,
  final int conflictsResolved = 0,
  final int errors = 0,
}) {
  PushStats copyWith({
    int? pushed,
    int? conflicts,
    int? conflictsResolved,
    int? errors,
  }) => PushStats(
    pushed: pushed ?? this.pushed,
    conflicts: conflicts ?? this.conflicts,
    conflictsResolved: conflictsResolved ?? this.conflictsResolved,
    errors: errors ?? this.errors,
  );
}

/// Service for pushing local changes to the server and settling outbox and
/// entity-table state in atomic transactions.
final class PushService({
  required final SyncDatabaseMixin _db,
  required final OutboxService _outbox,
  required final TransportAdapter _transport,
  required final ConflictService _conflictService,
  required final Map<String, SyncableTable<dynamic>> _tables,
  Set<String>? ownKinds,
  required final SyncConfig _config,
  required final StreamController<SyncEvent> _events,
  final SyncCancellationToken? _cancellation,
}) {
  final Set<String> _ownKinds = Set.unmodifiable(ownKinds ?? _tables.keys);

  bool get _hasEventListeners => _events.hasListener;

  /// Push operations from outbox.
  ///
  /// Only the kinds this service owns (table-backed and outbox-only): all of
  /// them by default, the ones in [kinds] when given — and naming a foreign
  /// kind is an [ArgumentError]. Another engine on the same database queues its
  /// operations in the same outbox; they used to be taken by a push of every
  /// kind and sent with this transport (QA N17).
  ///
  /// [runId] is the run this push is part of, for the [SyncErrorEvent]s it
  /// reports ([SyncErrorEvent.runId]).
  Future<PushStats> pushAll({
    Set<String>? kinds,
    int? runId,
    @internal RunFailureRecorder? failureRecorder,
  }) async {
    var pushed = 0;
    var conflicts = 0;
    var conflictsResolved = 0;
    var errors = 0;
    // Outside the `try`: a mistake of the caller, not a failed push.
    final own = ownKindsOf(_ownKinds, kinds, 'kinds');

    try {
      if (own.isEmpty) return const PushStats();

      while (true) {
        // Read and marked as taken in one transaction: an edit folded into
        // an op between the two would never be sent — the op would be
        // acknowledged with the payload read before it.
        final ops = await _db.writeInTransaction(() async {
          // One op per entity per batch: later ops of the same entity wait
          // for the next pass, after the server version the earlier one
          // produced has been written into their base (see the re-base
          // below). Sent in the same batch they would all carry the same, by
          // then stale, base; and an op must not be applied when an earlier
          // one of its entity failed — that one stays first, and the ones
          // behind it wait. Each entity's first op is picked in SQL, before
          // the page's limit: picked among the oldest `pageSize` ops, a row
          // with a backlog longer than that held every other row back — one
          // op per pass (edge-cases round, SP11). Only the ones sent are
          // taken: an edit may still be folded into the ones that wait.
          final firsts = await _outbox.take(
            limit: _config.pageSize,
            kinds: own,
            maxTryCountExclusive: _config.maxOutboxTryCount,
            firstPerEntity: true,
          );
          await _outbox.markTaken([
            for (final op in firsts) op.opId,
          ], at: _config.now());
          return firsts;
        });
        if (ops.isEmpty) break;

        final result = await _transport.push(ops);

        final opsById = {for (final op in ops) op.opId: op};
        final answered = <String>{};
        final doneOpIds = <String>{};
        final conflictOps = <Op, (PushConflict, ParsedServerRow)>{};
        // Canonical rows the server returned, per (kind, entity id): mirrored
        // into the local tables, and carried by the ops still queued behind
        // the pushed one, which hold the row as it was before.
        final serverRowsByEntity = <(String, String), Map<String, Object?>>{};
        // Validated and parsed write-back insertables (one fromJson per row).
        final parsedWriteBacks = <(String, String), ParsedServerRow>{};
        // Versions the server reported in this pass, per (kind, entity id).
        final serverVersions = <(String, String), DateTime>{};
        final failed = <String, String>{};
        // Failed for reasons that say nothing about the op (offline, expired
        // token, server down): recorded, but not counted as an attempt.
        final postponed = <String, String>{};
        // Announced once the local database reflects them.
        final opEvents = <SyncEvent>[];
        // The answers the server accepted that could not be written back.
        final unwritten = <(String, SyncException)>[];
        var hadPushErrors = false;
        var batchSuccessCount = 0;
        var batchErrorCount = 0;
        var batchConflictCount = 0;

        void failInBatch(Op op, Object error) {
          errors++;
          batchErrorCount++;
          hadPushErrors = true;
          // `maxOutboxTryCount` parks an op the server will never accept.
          // Counting a failure the op is not to blame for would park every
          // queued write of a device that was merely offline for a while.
          final info = SyncErrorInfo.fromError(error);
          failureRecorder?.recordOpFailure(op.kind, info);
          (info.isEnvironmental ? postponed : failed)[op.opId] = error
              .toString();
          if (_hasEventListeners) {
            opEvents.add(_failedEvent(op, error));
          }
        }

        for (final opResult in result.results) {
          final op = opsById[opResult.opId];
          if (op == null) {
            throw StateError(
              'The transport returned a result for "${opResult.opId}", which '
              'is not an operation of the pushed batch.',
            );
          }
          answered.add(op.opId);

          switch (opResult.result) {
            case PushSuccess(serverData: final answer):
              // Server may return the canonical row for upserts (with
              // trigger-bumped fields like updated_at). For delete success
              // the body is empty (HTTP 204), so serverData is null and
              // there is nothing to write back.
              var serverData = answer;
              if (serverData != null) {
                final parsed = parseServerRow(
                  _tables[op.kind],
                  op.id,
                  serverData,
                );
                if (parsed.unusable case final why?) {
                  // The server took the op: it is acknowledged. What it
                  // answered is neither written nor carried by the ops
                  // queued behind it — as with an answer that cannot be
                  // read.
                  unwritten.add((
                    op.kind,
                    ParseException(
                      'The server took the push of "${op.kind}" ${op.id}, '
                      'and its answer is not written back: $why',
                    ),
                  ));
                  serverData = null;
                } else {
                  serverRowsByEntity[(op.kind, op.id)] = serverData;
                  parsedWriteBacks[(op.kind, op.id)] = parsed;
                  _noteServerVersion(serverVersions, op, serverData);
                }
              }
              doneOpIds.add(op.opId);
              pushed++;
              batchSuccessCount++;
              if (_hasEventListeners) {
                final rows = _config.eventsCarryRows;
                opEvents.add(
                  OperationPushedEvent(
                    opId: op.opId,
                    kind: op.kind,
                    entityId: op.id,
                    operationType: op is UpsertOp
                        ? OpType.upsert
                        : OpType.delete,
                    payload: rows && op is UpsertOp ? op.payloadJson : null,
                    changedFields: rows && op is UpsertOp
                        ? op.changedFields
                        : null,
                    baseUpdatedAt: rows ? op.baseUpdatedAt : null,
                    serverData: rows ? serverData : null,
                  ),
                );
              }

            case final PushConflict conflict:
              // Validate the server's conflict payload once before settling
              // the batch so unusable payloads count as batch errors (not
              // conflicts) and are persisted in the same transaction without
              // re-running `fromJson` inside `ConflictService.resolve`.
              final parsed = parseServerRow(
                _tables[op.kind],
                op.id,
                conflict.serverData,
              );
              if (parsed.unusable case final why?) {
                failInBatch(
                  op,
                  TransportException(
                    'The server answered the push of "${op.kind}" ${op.id} '
                    'with a conflict whose record cannot be taken for it: '
                    '$why. Nothing was settled',
                  ),
                );
              } else {
                batchConflictCount++;
                conflictOps[op] = (conflict, parsed);
              }

            case PushNotFound():
              if (op is DeleteOp) {
                // Already gone: exactly what the delete wanted.
                doneOpIds.add(op.opId);
                batchSuccessCount++;
              } else {
                // The server has no such record and will not create it. This
                // used to be acknowledged like a success: the user's edit was
                // dropped without an event, a counter or a trace. It is a
                // rejection of this op, so it goes the way of every other
                // one: counted, stuck once the budget is used up, and then
                // the app decides (retry, or discard and take the server's
                // word that the record is gone).
                failInBatch(op, TransportException.httpError(404));
              }

            case final PushError error:
              failInBatch(op, error.error);
          }
        }

        // An op the transport did not answer stays queued. Treated as
        // anything but a failure it would be taken, pushed and ignored again
        // for as long as the transport keeps doing that.
        for (final op in ops) {
          if (!answered.contains(op.opId)) {
            failInBatch(
              op,
              const TransportException(
                'The transport returned no result for this operation; '
                'TransportAdapter.push must answer every op it is given.',
              ),
            );
          }
        }

        // One transaction per batch instead of one implicit transaction per
        // statement: the server rows, the acknowledgement and the re-base
        // land together or not at all, and table watchers fire once.
        if (doneOpIds.isNotEmpty || failed.isNotEmpty || postponed.isNotEmpty) {
          await _settleBatch(
            doneOpIds: doneOpIds,
            failed: failed,
            postponed: postponed,
            serverRowsByEntity: serverRowsByEntity,
            parsedWriteBacks: parsedWriteBacks,
            serverVersions: serverVersions,
            unwritten: unwritten,
          );
        }

        opEvents.forEach(_events.emit);
        for (final (kind, failure) in unwritten) {
          errors++;
          _emitSyncError(
            failure,
            failure.stackTrace,
            runId: runId,
            kind: kind,
            failureRecorder: failureRecorder,
          );
        }
        if (_hasEventListeners) {
          _events.emit(
            PushBatchProcessedEvent(
              batchSize: ops.length,
              successCount: batchSuccessCount,
              errorCount: batchErrorCount,
              conflictCount: batchConflictCount,
            ),
          );
        }

        // Each conflict is settled on its own, as soon as it is resolved.
        // They used to be acknowledged together after the loop — and
        // resolving one can throw: what the server reported is not a record
        // this app can read, the app's resolver fails, the forced push loses
        // the connection. That exception skipped the acknowledgement of
        // every conflict resolved before it (rows already rewritten, the
        // merge already on the server, the user already asked) and failed
        // the sync of the kind — on every attempt, because a conflict was
        // never counted as one.
        var hadUnresolvedConflicts = false;
        Future<void> recordImmediateFailure(
          Op op,
          Object error, {
          bool includeRows = true,
        }) async {
          // A failure of this op like any other: counted (unless it says
          // nothing about the op), stuck once the budget is used up, and
          // out of the way of the rest of the queue from then on.
          final info = SyncErrorInfo.fromError(error);
          failureRecorder?.recordOpFailure(op.kind, info);
          await _outbox.recordFailures(
            {op.opId: error.toString()},
            triedAt: _config.now(),
            countAttempts: !info.isEnvironmental,
          );
          errors++;
          hadPushErrors = true;
          if (_hasEventListeners) {
            _events.emit(_failedEvent(op, error, includeRows: includeRows));
          }
        }

        for (final MapEntry(key: op, value: (conflict, parsed))
            in conflictOps.entries) {
          conflicts++;
          final ConflictResolutionResult resolutionResult;
          try {
            resolutionResult = await _conflictService.resolveParsed(
              op,
              conflict,
              parsed,
            );
          } on Object catch (e) {
            await recordImmediateFailure(op, e, includeRows: false);
            continue;
          }

          switch (resolutionResult) {
            case ConflictUnresolved(:final rejectedReason?):
              conflicts--;
              // Nothing can be settled against it: the op stays queued,
              // as for a conflict answer without a record.
              await recordImmediateFailure(
                op,
                TransportException(
                  'The server answered the push of "${op.kind}" ${op.id} '
                  'with a conflict whose record cannot be taken for it: '
                  '$rejectedReason. Nothing was settled',
                ),
              );

            case final ConflictResolved resolved:
              conflictsResolved++;
              await _settleConflict(
                op,
                resolved,
                runId: runId,
                failureRecorder: failureRecorder,
              );

            case final ConflictUnresolved unresolved:
              hadUnresolvedConflicts = true;
              if (_cancellation?.isCancelled ?? false) break;
              if (unresolved.resolution is DeferResolution) {
                if (!_conflictService.persistsConflictMarks) {
                  await _outbox.recordConflict(
                    op.opId,
                    serverData: conflict.serverData,
                    serverTimestamp: conflict.serverTimestamp,
                    serverVersion: conflict.serverVersion,
                    at: _config.now(),
                  );
                }
              } else {
                // A resolution was made and could not be pushed: nothing
                // waits for a decision, the next sync resolves it again. Not
                // the operation's fault, so not counted.
                await _outbox.recordFailures(
                  {op.opId: ConflictService.forceFailed},
                  triedAt: _config.now(),
                  countAttempts: false,
                );
                if (unresolved.error case final error?) {
                  final info = SyncErrorInfo.fromError(error);
                  if (info.isEnvironmental) {
                    failureRecorder?.recordOpFailure(op.kind, info);
                    if (_hasEventListeners) {
                      _events.emit(_failedEvent(op, error));
                    }
                  }
                }
              }
          }

          if (_cancellation?.isCancelled ?? false) {
            hadUnresolvedConflicts = true;
            break;
          }
        }

        // Do not spin on the same operations in a single sync run. Failed
        // pushes and unresolved conflicts both stay in the outbox, so the
        // next `take` would return them again and produce the same result.
        // Leave them for the next sync attempt.
        if (hadPushErrors || hadUnresolvedConflicts) break;
      }
    } on SyncException {
      rethrow;
    } catch (e, st) {
      throw SyncOperationException(
        'Push failed',
        phase: 'push',
        cause: e,
        stackTrace: st,
      );
    }

    return PushStats(
      pushed: pushed,
      conflicts: conflicts,
      conflictsResolved: conflictsResolved,
      errors: errors,
    );
  }

  Future<void> _settleBatch({
    required Set<String> doneOpIds,
    required Map<String, String> failed,
    required Map<String, String> postponed,
    required Map<(String, String), Map<String, Object?>> serverRowsByEntity,
    required Map<(String, String), ParsedServerRow> parsedWriteBacks,
    required Map<(String, String), DateTime> serverVersions,
    required List<(String, SyncException)> unwritten,
  }) => _db.writeInTransaction(() async {
    await _outbox.ack(doneOpIds);
    // A row with operations still queued — an edit made while this
    // one was on its way, a delete queued behind an upsert, an op
    // stuck behind it — shows this device's version: the server's
    // answer is carried by those operations (the re-base below), and
    // the write-back of the last of them puts it into the row. It
    // used to be written here, over the newer edit — or over the
    // soft-deleted row, whose DELETE then wrote nothing back: a row
    // deleted here came back, "synced", until a pull.
    final waiting = serverRowsByEntity.isEmpty
        ? const <(String, String)>{}
        : await _outbox.queued(serverRowsByEntity.keys);
    if (serverRowsByEntity.isNotEmpty) {
      final byTable = <String, List<(String, Insertable<dynamic>)>>{};
      for (final key in serverRowsByEntity.keys) {
        final (kind, id) = key;
        if (!_tables.containsKey(kind) || waiting.contains(key)) continue;
        // An answer this app cannot read or store must not take the
        // acknowledgement with it: the server has the operation.
        final parsed = parsedWriteBacks[key]!;
        if (parsed.parseError case (final e, final st)) {
          unwritten.add((
            kind,
            ParseException(
              'The server took the push of "$kind" $id, and its answer could '
              'not be read: $e',
              e,
              st,
            ),
          ));
        } else if (parsed.insertable case final row?) {
          (byTable[kind] ??= []).add((id, row));
        }
      }
      for (final MapEntry(key: kind, value: rows) in byTable.entries) {
        await batchUpsertWithFallback<(String, Insertable<dynamic>)>(
          _db,
          _tables[kind]!.table,
          rows,
          insertableOf: (entry) => entry.$2,
          onRowError: (entry, e, st) => unwritten.add((
            kind,
            DatabaseException(
              'The server took the push of "$kind" ${entry.$1}, and its answer '
              'could not be stored: $e',
              e,
              st,
            ),
          )),
        );
      }
    }
    if (failed.isNotEmpty) {
      await _outbox.recordFailures(failed, triedAt: _config.now());
    }
    if (postponed.isNotEmpty) {
      await _outbox.recordFailures(
        postponed,
        triedAt: _config.now(),
        countAttempts: false,
      );
    }
    // Ops still queued for these entities were enqueued against the
    // version we just replaced; without this they would be rejected
    // as conflicts with our own write. Only touch entities that
    // actually have queued ops (avoiding a redundant outbox scan when
    // `waiting` is empty).
    if (waiting.isNotEmpty) {
      await _outbox.rebaseAll(
        {for (final key in waiting) key: ?serverVersions[key]},
        serverRows: {for (final key in waiting) key: ?serverRowsByEntity[key]},
      );
    }
  });

  Future<void> _settleConflict(
    Op op,
    ConflictResolved resolved, {
    required int? runId,
    required RunFailureRecorder? failureRecorder,
  }) async {
    var writeBackError = resolved.writeBackError;
    await _db.writeInTransaction(() async {
      await _outbox.ack([op.opId]);
      if (resolved.writeBackRow case final row?) {
        final waiting = await _outbox.queued([(op.kind, op.id)]);
        if (waiting.isEmpty) {
          try {
            await _db.into(_tables[op.kind]!.table).insertOnConflictUpdate(row);
          } on Object catch (e, st) {
            writeBackError = (e, st);
          }
          return;
        }
      }
      // A queued edit of the same row pushed as it was would put the
      // row back the way it was before the resolution.
      if (resolved.serverData case final serverData?) {
        final versions = <(String, String), DateTime>{};
        _noteServerVersion(versions, op, serverData);
        await _outbox.rebaseAll(
          versions,
          serverRows: {(op.kind, op.id): serverData},
        );
      }
    });
    if (writeBackError case (final error, final stackTrace)) {
      _emitSyncError(
        error,
        stackTrace,
        runId: runId,
        kind: op.kind,
        failureRecorder: failureRecorder,
      );
    }
  }

  void _emitSyncError(
    Object error,
    StackTrace? stackTrace, {
    required int? runId,
    required String kind,
    required RunFailureRecorder? failureRecorder,
  }) {
    failureRecorder?.recordError(SyncErrorInfo.fromError(error));
    if (_hasEventListeners) {
      _events.emit(
        SyncErrorEvent.of(
          SyncPhase.push,
          error,
          stackTrace: stackTrace,
          runId: runId,
          kind: kind,
        ),
      );
    }
  }

  OperationFailedEvent _failedEvent(
    Op op,
    Object error, {
    bool includeRows = true,
  }) {
    final rows = includeRows && _config.eventsCarryRows;
    return OperationFailedEvent(
      opId: op.opId,
      kind: op.kind,
      entityId: op.id,
      error: error,
      willRetry: true,
      payload: rows && op is UpsertOp ? op.payloadJson : null,
      changedFields: rows && op is UpsertOp ? op.changedFields : null,
      baseUpdatedAt: rows ? op.baseUpdatedAt : null,
    );
  }

  /// Records the version carried by a canonical row the server returned.
  static void _noteServerVersion(
    Map<(String, String), DateTime> versions,
    Op op,
    Map<String, Object?> serverData,
  ) {
    if (ConflictUtils.extractTimestamp(serverData) case final version?) {
      versions[(op.kind, op.id)] = version;
    }
  }
}
