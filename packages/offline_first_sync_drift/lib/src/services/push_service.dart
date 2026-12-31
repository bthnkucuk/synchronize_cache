import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/base_precision.dart';
import 'package:offline_first_sync_drift/src/internal/cancellation.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/own_kinds.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/services/conflict_service.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Push operation statistics.
class PushStats {
  const PushStats({
    this.pushed = 0,
    this.conflicts = 0,
    this.conflictsResolved = 0,
    this.errors = 0,
  });

  final int pushed;
  final int conflicts;
  final int conflictsResolved;
  final int errors;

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

/// Service for pushing local changes to the server.
@immutable
final class PushService {
  PushService({
    required this._db,
    required this._outbox,
    required this._transport,
    required this._conflictService,
    required this._tables,
    Set<String>? ownKinds,
    required this._config,
    required this._events,
  }) : _ownKinds = Set.unmodifiable(ownKinds ?? _tables.keys),
       _cancellation = null,
       _isEngineConflictService = false,
       _hasEventListenersCallback = null;

  @internal
  PushService.engine({
    required this._db,
    required this._outbox,
    required this._transport,
    required this._conflictService,
    required this._tables,
    Set<String>? ownKinds,
    required this._config,
    required this._events,
    required SyncCancellationToken this._cancellation,
    required bool Function() hasEventListeners,
  }) : _ownKinds = Set.unmodifiable(ownKinds ?? _tables.keys),
       _isEngineConflictService = true,
       _hasEventListenersCallback = hasEventListeners;

  final GeneratedDatabase _db;
  final OutboxService _outbox;
  final TransportAdapter _transport;
  final ConflictService<dynamic> _conflictService;
  final Map<String, SyncableTable<dynamic>> _tables;
  final Set<String> _ownKinds;
  final SyncConfig _config;
  final StreamController<SyncEvent> _events;
  final SyncCancellationToken? _cancellation;
  final bool _isEngineConflictService;
  final bool Function()? _hasEventListenersCallback;

  bool get _hasEventListeners =>
      _hasEventListenersCallback?.call() ?? _events.hasListener;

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
  Future<PushStats> pushAll({Set<String>? kinds, int? runId}) async {
    final counters = _PushCounters();
    // Outside the `try`: a mistake of the caller, not a failed push.
    final own = ownKindsOf(_ownKinds, kinds, 'kinds');

    try {
      if (own.isEmpty) {
        return counters.toStats();
      }

      while (true) {
        // Read and marked as taken in one transaction: an edit folded into
        // an op between the two would never be sent — the op would be
        // acknowledged with the payload read before it.
        final taken = await _db.transaction(() async {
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
        if (taken.isEmpty) break;

        final preciseOps = BasePrecisionRecovery(
          _db,
          _tables,
        ).withPreciseBases(taken);
        final ops = preciseOps is Future<List<Op>>
            ? await preciseOps
            : preciseOps;

        final result = await _pushBatch(ops);

        final opsById = {for (final op in ops) op.opId: op};
        final answered = <String>{};
        final doneOpIds = <String>{};
        final conflictOps = <Op, PushConflict>{};
        final parsedConflicts = <Op, ParsedServerRow>{};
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
        var hadPushErrors = false;
        var batchSuccessCount = 0;
        var batchErrorCount = 0;
        var batchConflictCount = 0;

        void fail(Op op, Object error) {
          counters.errors++;
          batchErrorCount++;
          hadPushErrors = true;
          // `maxOutboxTryCount` parks an op the server will never accept.
          // Counting a failure the op is not to blame for would park every
          // queued write of a device that was merely offline for a while.
          final environmental = SyncErrorInfo.fromError(error).isEnvironmental;
          (environmental ? postponed : failed)[op.opId] = error.toString();
          final rows = _config.eventsCarryRows;
          opEvents.add(
            OperationFailedEvent(
              opId: op.opId,
              kind: op.kind,
              entityId: op.id,
              error: error,
              willRetry: environmental || !_config.skipConflictingOps,
              payload: rows ? _payloadOf(op) : null,
              changedFields: rows ? _changedFieldsOf(op) : null,
              baseUpdatedAt: rows ? op.baseUpdatedAt : null,
            ),
          );
        }

        // The answers the server accepted that could not be written back.
        final unwritten = <(String, SyncException)>[];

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
              counters.pushed++;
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
                    payload: rows ? _payloadOf(op) : null,
                    changedFields: rows ? _changedFieldsOf(op) : null,
                    baseUpdatedAt: rows ? op.baseUpdatedAt : null,
                    serverData: rows ? serverData : null,
                  ),
                );
              }

            case final PushConflict conflict:
              final parsed = parseServerRow(
                _tables[op.kind],
                op.id,
                conflict.serverData,
              );
              if (parsed.unusable case final why?) {
                // Nothing can be settled against it: the op stays queued,
                // as for a conflict answer without a record.
                fail(
                  op,
                  TransportException(
                    'The server answered the push of "${op.kind}" ${op.id} '
                    'with a conflict whose record cannot be taken for it: '
                    '$why. Nothing was settled',
                  ),
                );
              } else {
                counters.conflicts++;
                batchConflictCount++;
                conflictOps[op] = conflict;
                parsedConflicts[op] = parsed;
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
                fail(op, TransportException.httpError(404));
              }

            case final PushError error:
              fail(op, error.error);
          }
        }

        // An op the transport did not answer stays queued. Treated as
        // anything but a failure it would be taken, pushed and ignored again
        // for as long as the transport keeps doing that.
        for (final op in ops) {
          if (!answered.contains(op.opId)) {
            fail(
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
          await _db.transaction(() async {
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
                if (!_tables.containsKey(kind) || waiting.contains(key)) {
                  continue;
                }
                // An answer this app cannot read or store must not take the
                // acknowledgement with it: the server has the operation.
                final parsed = parsedWriteBacks[key]!;
                if (parsed.parseError case (final e, final st)) {
                  unwritten.add((
                    kind,
                    ParseException(
                      'The server took the push of "$kind" $id, and its answer '
                      'could not be read: $e',
                      e,
                      st,
                    ),
                  ));
                } else if (parsed.insertable case final row?) {
                  (byTable[kind] ??= []).add((id, row));
                }
              }
              for (final MapEntry(key: kind, value: rows) in byTable.entries) {
                await _writeBackBatch(kind, _tables[kind]!, rows, unwritten);
              }
            }
            if (failed.isNotEmpty) {
              await _outbox.recordFailuresInTransaction(
                failed,
                triedAt: _config.now(),
              );
            }
            if (postponed.isNotEmpty) {
              await _outbox.recordFailuresInTransaction(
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
                serverRows: {
                  for (final key in waiting) key: ?serverRowsByEntity[key],
                },
              );
            }
          });
        }

        opEvents.forEach(_events.emit);
        for (final (kind, failure) in unwritten) {
          counters.errors++;
          _events.emit(
            SyncErrorEvent.of(
              SyncPhase.push,
              failure,
              stackTrace: failure.stackTrace,
              runId: runId,
              kind: kind,
            ),
          );
        }
        _events.emit(
          PushBatchProcessedEvent(
            batchSize: ops.length,
            successCount: batchSuccessCount,
            errorCount: batchErrorCount,
            conflictCount: batchConflictCount,
          ),
        );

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
        for (final MapEntry(key: op, value: conflict) in conflictOps.entries) {
          final settledConflictOpIds = <String>{};
          final resolvedVersions = <(String, String), DateTime>{};
          final resolvedRows = <(String, String), Map<String, Object?>>{};
          // Parsed server row for write-back inside the single settlement
          // transaction (resolved or given-up), plus any restore/parse error.
          Insertable<dynamic>? restoreRow;
          (Object, StackTrace)? unrestored;

          final ConflictResolutionResult result;
          try {
            result = _isEngineConflictService
                ? await _conflictService.resolveFromPush(
                    op,
                    conflict,
                    runId: runId,
                    preParsed: parsedConflicts[op],
                  )
                : await _conflictService.resolve(op, conflict, runId: runId);
          } on Object catch (e) {
            // A failure of this op like any other: counted (unless it says
            // nothing about the op), stuck once the budget is used up, and
            // out of the way of the rest of the queue from then on.
            final failure = <String, String>{op.opId: e.toString()};
            final environmental = SyncErrorInfo.fromError(e).isEnvironmental;
            await _outbox.recordFailures(
              failure,
              triedAt: _config.now(),
              countAttempts: !environmental,
            );
            counters.errors++;
            hadPushErrors = true;
            _events.emit(
              OperationFailedEvent(
                opId: op.opId,
                kind: op.kind,
                entityId: op.id,
                error: e,
                willRetry: true,
              ),
            );
            continue;
          }

          if (!result.resolved &&
              !result.givenUp &&
              (_cancellation?.isCancelled ?? false)) {
            hadUnresolvedConflicts = true;
            break;
          }

          if (result.resolved) {
            counters.conflictsResolved++;
            settledConflictOpIds.add(op.opId);
            restoreRow = result.pendingWriteBack;
            final serverData = result.serverData;
            // The answer to the resolution's push, when it can be taken for
            // the row: the edits queued behind are re-based onto it.
            if (serverData != null &&
                (result.serverDataValidated ||
                    _whyUnusable(op, serverData) == null)) {
              resolvedRows[(op.kind, op.id)] = serverData;
              _noteServerVersion(resolvedVersions, op, serverData);
            }
          } else if (result.givenUp) {
            // Nobody can decide the conflict, and skipConflictingOps gives the
            // op up — only then: a deferral, a resolution that did not go
            // through and a record that kept changing keep it queued. Giving
            // up on the op must not leave its effect in the local row, where
            // nothing would mark it as unsent any more: the row becomes what
            // the server reported — written with the acknowledgement below,
            // unless newer operations of the row are queued: those own it
            // until they are through, re-based onto the server's row so the
            // dropped edit does not travel with them.
            settledConflictOpIds.add(op.opId);
            final parsed = parsedConflicts[op];
            if (_tables[op.kind] != null && parsed != null) {
              if (parsed.parseError case (final e, final st)) {
                unrestored = (e, st);
              } else {
                restoreRow = parsed.insertable;
              }
            }
            if (unrestored == null) {
              resolvedRows[(op.kind, op.id)] = conflict.serverData;
            }
            _noteServerVersion(resolvedVersions, op, conflict.serverData);
            resolvedVersions.putIfAbsent((
              op.kind,
              op.id,
            ), () => conflict.serverTimestamp);
          } else {
            hadUnresolvedConflicts = true;
            if (result.resolution is DeferResolution &&
                !_isEngineConflictService) {
              await _outbox.recordConflict(
                op.opId,
                serverData: conflict.serverData,
                serverTimestamp: conflict.serverTimestamp,
                serverVersion: conflict.serverVersion,
                at: _config.now(),
              );
            }
            if (result.resolution is! DeferResolution) {
              // A resolution was made and could not be pushed: nothing
              // waits for a decision, the next sync resolves it again. Not
              // the operation's fault, so not counted.
              await _outbox.recordFailures(
                {op.opId: ConflictService.forceFailed},
                triedAt: _config.now(),
                countAttempts: false,
              );
              if (result.error case final error?
                  when SyncErrorInfo.fromError(error).isEnvironmental) {
                final rows = _config.eventsCarryRows;
                _events.emit(
                  OperationFailedEvent(
                    opId: op.opId,
                    kind: op.kind,
                    entityId: op.id,
                    error: error,
                    willRetry: true,
                    payload: rows ? _payloadOf(op) : null,
                    changedFields: rows ? _changedFieldsOf(op) : null,
                    baseUpdatedAt: rows ? op.baseUpdatedAt : null,
                  ),
                );
              }
            }
          }

          if (settledConflictOpIds.isNotEmpty) {
            final row = restoreRow;
            await _db.transaction(() async {
              await _outbox.ack(settledConflictOpIds);
              if (row != null) {
                final waiting = await _outbox.queued([(op.kind, op.id)]);
                if (waiting.isEmpty) {
                  try {
                    await _db
                        .into(_tables[op.kind]!.table)
                        .insertOnConflictUpdate(row);
                  } on Object catch (e, st) {
                    unrestored = (e, st);
                  }
                  return;
                }
              }
              // A queued edit of the same row pushed as it was would put the
              // row back the way it was before the resolution.
              await _outbox.rebaseAll(
                resolvedVersions,
                serverRows: resolvedRows,
              );
            });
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
        if (hadPushErrors || hadUnresolvedConflicts) {
          break;
        }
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

    return counters.toStats();
  }

  static Map<String, Object?>? _payloadOf(Op op) => switch (op) {
    UpsertOp(:final payloadJson) => payloadJson,
    DeleteOp() => null,
  };

  static Set<String>? _changedFieldsOf(Op op) => switch (op) {
    UpsertOp(:final changedFields) => changedFields,
    DeleteOp() => null,
  };

  /// Why [serverData], the record the server answered [op] with, cannot be
  /// taken for [op]'s row ([whyNotTheRow]) — null when it can.
  String? _whyUnusable(Op op, Map<String, Object?> serverData) =>
      whyNotTheRow(_tables[op.kind], op.id, serverData);

  /// Records the version carried by a canonical row the server returned.
  void _noteServerVersion(
    Map<(String, String), DateTime> versions,
    Op op,
    Map<String, Object?> serverData,
  ) {
    if (ConflictUtils.extractTimestamp(serverData) case final version?) {
      versions[(op.kind, op.id)] = version;
    }
  }

  /// Writes canonical server rows for [kind] back in one batched statement,
  /// falling back to per-row writes on error so one bad row does not drop the
  /// rest of the batch or its acknowledgement.
  Future<void> _writeBackBatch(
    String kind,
    SyncableTable<dynamic> tableConfig,
    List<(String, Insertable<dynamic>)> rows,
    List<(String, SyncException)> unwritten,
  ) async {
    try {
      await _db.batch(
        (b) => b.insertAllOnConflictUpdate(tableConfig.table, [
          for (final (_, row) in rows) row,
        ]),
      );
    } on Object catch (e, st) {
      if (rows.length == 1) {
        unwritten.add((
          kind,
          DatabaseException(
            'The server took the push of "$kind" ${rows.single.$1}, and its '
            'answer could not be stored: $e',
            e,
            st,
          ),
        ));
        return;
      }
      for (final (id, row) in rows) {
        try {
          await _db.into(tableConfig.table).insertOnConflictUpdate(row);
        } on Object catch (rowError, rowSt) {
          unwritten.add((
            kind,
            DatabaseException(
              'The server took the push of "$kind" $id, and its answer could '
              'not be stored: $rowError',
              rowError,
              rowSt,
            ),
          ));
        }
      }
    }
  }

  Future<BatchPushResult> _pushBatch(List<Op> ops) {
    if (!_config.retryTransportErrorsInEngine) {
      return _transport.push(ops);
    }
    return _pushBatchWithRetry(ops);
  }

  Future<BatchPushResult> _pushBatchWithRetry(List<Op> ops) async {
    var attempt = 0;
    while (true) {
      try {
        attempt++;
        return await _transport.push(ops);
      } catch (e, st) {
        if (attempt >= _config.maxPushRetries) {
          throw MaxRetriesExceededException(
            'Push failed after $attempt attempts',
            attempts: attempt,
            maxRetries: _config.maxPushRetries,
            cause: e,
            stackTrace: st,
          );
        }
        final backoff =
            _config.backoffMin *
            math.pow(_config.backoffMultiplier, attempt - 1);
        final delay = backoff > _config.backoffMax
            ? _config.backoffMax
            : backoff;

        if (!await delayWithCancellation(_cancellation, delay)) {
          Error.throwWithStackTrace(e, st);
        }
      }
    }
  }
}

class _PushCounters {
  int pushed = 0;
  int conflicts = 0;
  int conflictsResolved = 0;
  int errors = 0;

  PushStats toStats() => PushStats(
    pushed: pushed,
    conflicts: conflicts,
    conflictsResolved: conflictsResolved,
    errors: errors,
  );
}
