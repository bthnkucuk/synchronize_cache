import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/fingerprint.dart';
import 'package:offline_first_sync_drift/src/internal/cancellation.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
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
    this.givenUp = false,
    this.error,
    this.pendingWriteBack,
    this.serverDataValidated = false,
  });

  /// Whether the conflict settled itself because the server had what the
  /// operation would send already — see
  /// [ConflictResolvedEvent.alreadyOnServer].
  final bool alreadyOnServer;

  /// Whether the conflict was resolved.
  final bool resolved;

  /// Whether the operation is given up, unresolved: nobody can decide its
  /// conflict — the `manual` strategy without a resolver — and
  /// [SyncConfig.skipConflictingOps] is on. The push removes it from the
  /// outbox and writes the record the conflict reported into its row. Any
  /// other unresolved conflict keeps its operation queued, the flag on or
  /// off.
  final bool givenUp;

  /// The resolution that was applied — the strategy's, or the resolver's
  /// answer. With [resolved] false it tells a decision that is still
  /// pending ([DeferResolution]) from one that was made and could not be
  /// pushed. Null when none was made: a result made by hand, or one
  /// [givenUp].
  final ConflictResolution? resolution;

  /// Data after resolution.
  final Map<String, Object?>? resultData;

  /// The entity as the server holds it after the resolution, when known: the
  /// server's row for `AcceptServer`, the row returned by the force push
  /// otherwise. Its `updated_at` is the version later ops must be based on.
  final Map<String, Object?>? serverData;

  /// The transport error that kept the resolution push from going through,
  /// when it failed with a [PushError].
  final Object? error;

  /// Deferred local-table write-back insertable to apply inside the push
  /// settlement transaction (engine path only; null when already written or
  /// nothing to write back).
  @internal
  final Insertable<dynamic>? pendingWriteBack;

  /// Whether [serverData] has already passed `parseServerRow` usability checks
  /// so `PushService` does not re-parse it with `fromJson`.
  @internal
  final bool serverDataValidated;
}

/// Service for sync conflict resolution.
@immutable
class ConflictService<DB extends SyncDatabaseMixin> {
  const ConflictService({
    required this._db,
    required this._transport,
    required this._tables,
    required this._config,
    required this._tableConflictConfigs,
    required this._events,
  }) : _cancellation = null,
       _outbox = null,
       _deferWriteBack = false,
       _hasEventListenersCallback = null;

  @internal
  const ConflictService.engine({
    required this._db,
    required this._transport,
    required this._tables,
    required this._config,
    required this._tableConflictConfigs,
    required this._events,
    required SyncCancellationToken this._cancellation,
    required OutboxService this._outbox,
    required bool Function() hasEventListeners,
  }) : _deferWriteBack = true,
       _hasEventListenersCallback = hasEventListeners;

  final DB _db;
  final TransportAdapter _transport;
  final Map<String, SyncableTable<dynamic>> _tables;
  final SyncConfig _config;
  final Map<String, TableConflictConfig> _tableConflictConfigs;
  final StreamController<SyncEvent> _events;
  final SyncCancellationToken? _cancellation;
  final OutboxService? _outbox;
  final bool _deferWriteBack;
  final bool Function()? _hasEventListenersCallback;

  bool get _hasEventListeners =>
      _hasEventListenersCallback?.call() ?? _events.hasListener;

  /// Resolve conflict for an operation.
  ///
  /// A resolution that has to be pushed — `AcceptMerged`, and `AcceptClient`
  /// of any strategy but `clientWins` — is pushed as a write based on the
  /// version of the record it was made against (the `updated_at` of
  /// [PushConflict.serverData]), under an idempotency key of its own. Should
  /// the server hold a newer record by then — another device wrote it, or
  /// resolved the same conflict — it answers with that one, and the conflict
  /// is resolved again against it: the strategy runs again, a resolver is
  /// asked again. [SyncConfig.maxConflictRetries] rounds at most; then the
  /// conflict is left unresolved ([ConflictUnresolvedEvent]) and the next
  /// sync resolves it again. A resolution used to be a forced push, which
  /// wrote over such a record unseen (C-3 of the core review of 2026-09-27).
  ///
  /// Forced, as before: `clientWins` — this device's version wins whatever
  /// the server holds, so a newer record would lose to it all the same — a
  /// resolution with no version to be based on (the record the server
  /// reported carries none), and one the server turns down with the very
  /// version it was based on: a server that cannot match its own versions as
  /// the client sends them back (`docs/backend-transport.md`, "Comparing
  /// Versions") would turn down every conditional write.
  ///
  /// A `manual` conflict without a resolver has nobody to decide it: it
  /// waits like a deferred one, or, with [SyncConfig.skipConflictingOps], its
  /// operation is given up ([ConflictResolutionResult.givenUp]).
  ///
  /// [runId] is the run the conflict was met in, for the events that report
  /// a failure on the way ([SyncErrorEvent.runId]).
  Future<ConflictResolutionResult> resolve(
    Op op,
    PushConflict serverConflict, {
    int? runId,
  }) => resolveFromPush(op, serverConflict, runId: runId);

  /// Internal entry point used by [PushService.engine] to pass the already
  /// validated/parsed [preParsed] row of [serverConflict.serverData] so
  /// `fromJson` runs once instead of three times.
  @internal
  Future<ConflictResolutionResult> resolveFromPush(
    Op op,
    PushConflict serverConflict, {
    int? runId,
    ParsedServerRow? preParsed,
  }) async {
    final tableConfig = _tableConflictConfigs[op.kind];
    final strategy = tableConfig?.strategy ?? _config.conflictStrategy;
    final rounds = math.max(1, _config.maxConflictRetries);

    var reported = serverConflict;
    for (var round = 1; ; round++) {
      final conflict = _conflictOf(op, reported);
      final parsedInitial =
          identical(reported.serverData, serverConflict.serverData)
          ? preParsed
          : null;

      if (_hasEventListeners) {
        _events.emit(
          ConflictDetectedEvent(conflict: conflict, strategy: strategy),
        );
      }

      // Nothing to decide when the server has what this operation would
      // send: two devices made the same edit (QA N22 — two windows set a todo
      // "done: no", and the dialog asked with nothing changed anywhere), or
      // deleted the same row. Whatever the strategy, the outcome is the
      // server's row.
      if (_alreadyOnServer(op, conflict)) {
        return _settleAlreadyOnServer(op, conflict, preParsed: parsedInitial);
      }

      // A delete carries no local data, so there is nothing to merge: the
      // only choices are to delete anyway or to keep what the other side
      // wrote. The merging strategies exist to lose nothing, so the edit
      // survives and the delete is dropped. They used to answer
      // `AcceptMerged`, which cannot be pushed for a delete: the op was
      // reported unresolved, never counted as an attempt, and retried by
      // every sync forever — under `autoPreserve`, the default.
      final FutureOr<ConflictResolution?> rawResolution =
          op is DeleteOp && _merges(strategy)
          ? const AcceptServer()
          : _determineResolution(op, conflict, strategy, tableConfig);
      final resolution = rawResolution is Future<ConflictResolution?>
          ? await rawResolution
          : rawResolution;
      if (resolution == null) return _undecided(op, conflict);

      switch (await _applyResolution(
        op,
        conflict,
        resolution,
        strategy: strategy,
        runId: runId,
        preParsed: parsedInitial,
      )) {
        case _Settled(:final result):
          return result;
        case _Superseded(:final newer) when round < rounds:
          reported = newer;
        case _Superseded(:final newer):
          if (_hasEventListeners) {
            _events.emit(
              ConflictUnresolvedEvent(
                conflict: _conflictOf(op, newer),
                reason: _changedMeanwhile(rounds),
              ),
            );
          }
          return ConflictResolutionResult(
            resolved: false,
            resolution: resolution,
          );
      }
    }
  }

  /// The conflict of [op] with the record [reported].
  Conflict _conflictOf(Op op, PushConflict reported) => Conflict(
    kind: op.kind,
    entityId: op.id,
    opId: op.opId,
    localData: op is UpsertOp ? op.payloadJson : <String, Object?>{},
    serverData: reported.serverData,
    localTimestamp: op.localTimestamp,
    serverTimestamp: reported.serverTimestamp,
    serverVersion: reported.serverVersion,
    changedFields: op is UpsertOp ? op.changedFields : null,
    operationType: op is DeleteOp ? OpType.delete : OpType.upsert,
  );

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
    Conflict conflict, {
    ParsedServerRow? preParsed,
  }) async {
    final (:pendingWriteBack, :validated) = await _prepareOrWriteServerRow(
      op,
      conflict.serverData,
      preParsed: preParsed,
    );
    if (_hasEventListeners) {
      _events.emit(
        ConflictResolvedEvent(
          conflict: conflict,
          resolution: const AcceptServer(),
          resultData: conflict.serverData,
          alreadyOnServer: true,
        ),
      );
    }
    return ConflictResolutionResult(
      resolved: true,
      resultData: conflict.serverData,
      serverData: conflict.serverData,
      resolution: const AcceptServer(),
      alreadyOnServer: true,
      pendingWriteBack: pendingWriteBack,
      serverDataValidated: validated,
    );
  }

  bool _merges(ConflictStrategy strategy) =>
      strategy == ConflictStrategy.merge ||
      strategy == ConflictStrategy.autoPreserve;

  Future<void> _persistConflictMark(Op op, Conflict conflict) async {
    if (_outbox case final outbox?) {
      await outbox.recordConflict(
        op.opId,
        serverData: conflict.serverData,
        serverTimestamp: conflict.serverTimestamp,
        serverVersion: conflict.serverVersion,
        at: _config.now(),
      );
    }
  }

  /// What [strategy] decides for [conflict] — null when nobody can decide
  /// it: the `manual` strategy without a resolver ([_undecided]).
  FutureOr<ConflictResolution?> _determineResolution(
    Op op,
    Conflict conflict,
    ConflictStrategy strategy,
    TableConflictConfig? tableConfig,
  ) {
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
        if (resolver == null) return null;
        return _resolveManually(op, conflict, resolver);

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

  Future<ConflictResolution> _resolveManually(
    Op op,
    Conflict conflict,
    ConflictResolver resolver,
  ) async {
    // Written down right before a manual resolver is asked: that may be a
    // dialog the app is closed over, so the conflict must survive a restart.
    await _persistConflictMark(op, conflict);
    return resolver(conflict);
  }

  /// A conflict nobody can decide — the `manual` strategy without a resolver,
  /// neither the table's nor [SyncConfig.conflictResolver]. It waits for a
  /// decision as a deferred one does, and the next sync meets it again; with
  /// [SyncConfig.skipConflictingOps] its operation is given up instead
  /// ([ConflictResolutionResult.givenUp]), and the one event says so — not
  /// "deferred", which a given-up operation is not.
  Future<ConflictResolutionResult> _undecided(Op op, Conflict conflict) async {
    if (_config.skipConflictingOps) {
      if (_hasEventListeners) {
        _events.emit(
          ConflictUnresolvedEvent(conflict: conflict, reason: givenUp),
        );
      }
      return const ConflictResolutionResult(resolved: false, givenUp: true);
    }
    await _persistConflictMark(op, conflict);
    if (_hasEventListeners) {
      _events
        ..emit(
          ConflictUnresolvedEvent(
            conflict: conflict,
            reason: 'No conflict resolver provided for manual strategy',
          ),
        )
        ..emit(
          ConflictUnresolvedEvent(
            conflict: conflict,
            reason: 'Resolution deferred',
          ),
        );
    }
    return const ConflictResolutionResult(
      resolved: false,
      resolution: DeferResolution(),
    );
  }

  /// The two times that decide lastWriteWins: the values of [field] in the
  /// two records when it names one both carry readably, else the time the
  /// operation was queued and the server's version.
  (DateTime, DateTime) _lastWriteTimes(Conflict conflict, String? field) {
    if (field != null) {
      final local = tryParseServerTimestamp(conflict.localData[field]);
      final server = tryParseServerTimestamp(conflict.serverData[field]);
      if (local != null && server != null) return (local, server);
    }
    return (conflict.localTimestamp, conflict.serverTimestamp);
  }

  /// One round of [resolution]: settled — resolved, or given up on until the
  /// next sync — or superseded by a newer record the server answered its
  /// push with ([_pushResolution]).
  Future<_Round> _applyResolution(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    required ConflictStrategy strategy,
    int? runId,
    ParsedServerRow? preParsed,
  }) async {
    switch (resolution) {
      case AcceptServer():
        final (:pendingWriteBack, :validated) = await _prepareOrWriteServerRow(
          op,
          conflict.serverData,
          preParsed: preParsed,
        );
        if (_hasEventListeners) {
          _events.emit(
            ConflictResolvedEvent(
              conflict: conflict,
              resolution: resolution,
              resultData: conflict.serverData,
            ),
          );
        }
        return _Settled(
          ConflictResolutionResult(
            resolved: true,
            resultData: conflict.serverData,
            serverData: conflict.serverData,
            resolution: resolution,
            pendingWriteBack: pendingWriteBack,
            serverDataValidated: validated,
          ),
        );

      case AcceptClient():
        return _pushAndSettle(
          op,
          conflict,
          resolution,
          resultData: conflict.localData,
          force: strategy == ConflictStrategy.clientWins,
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
            strategy: strategy,
            runId: runId,
            preParsed: preParsed,
          );
        }
        // Every merge is announced when external listeners are attached,
        // skipping O(fields) deep-equals work when nobody listens.
        if (_hasEventListeners) {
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
        }
        return _pushAndSettle(
          op,
          conflict,
          resolution,
          resultData: mergedData,
          merged: mergedData,
          force: false,
        );

      case DeferResolution():
        if (_hasEventListeners) {
          _events.emit(
            ConflictUnresolvedEvent(
              conflict: conflict,
              reason: 'Resolution deferred',
            ),
          );
        }
        return _Settled(
          ConflictResolutionResult(resolved: false, resolution: resolution),
        );

      case DiscardOperation():
        // The operation is dropped, and with it its effect on the row: the
        // row becomes the server's version the conflict reported. It used
        // to be left as it was — the dropped edit in a row that looked
        // synced — trusting a later pull to bring the server's version; a
        // pull leaves a row with operations queued alone, so one that ran
        // while this one waited would not bring it again.
        (Object, StackTrace)? unrestored;
        Insertable<dynamic>? pendingWriteBack;
        var validated = false;
        try {
          final prepared = await _prepareOrWriteServerRow(
            op,
            conflict.serverData,
            preParsed: preParsed,
          );
          pendingWriteBack = prepared.pendingWriteBack;
          validated = prepared.validated;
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
        if (_hasEventListeners) {
          _events.emit(
            ConflictResolvedEvent(conflict: conflict, resolution: resolution),
          );
        }
        return _Settled(
          ConflictResolutionResult(
            resolved: true,
            serverData: unrestored == null ? conflict.serverData : null,
            resolution: resolution,
            pendingWriteBack: pendingWriteBack,
            serverDataValidated: validated,
          ),
        );
    }
  }

  Future<_Round> _pushAndSettle(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    required Map<String, Object?> resultData,
    Map<String, Object?>? merged,
    required bool force,
  }) async {
    final (:done, :newer, :error, :pendingWriteBack, :validated) =
        await _pushResolution(op, conflict, merged: merged, force: force);
    if (newer != null) return _Superseded(newer);
    if (done != null) {
      if (_hasEventListeners) {
        _events.emit(
          ConflictResolvedEvent(
            conflict: conflict,
            resolution: resolution,
            resultData: resultData,
          ),
        );
      }
    } else if (_hasEventListeners) {
      _events.emit(
        ConflictUnresolvedEvent(conflict: conflict, reason: forceFailed),
      );
    }
    return _Settled(
      ConflictResolutionResult(
        resolved: done != null,
        resultData: done != null ? resultData : null,
        serverData: done?.serverData,
        resolution: resolution,
        error: error,
        pendingWriteBack: pendingWriteBack,
        serverDataValidated: validated,
      ),
    );
  }

  /// Pushes the resolution of [conflict] — [merged], or what [op] sends —
  /// and returns the server's success ([done]), or the newer record it
  /// answered with ([newer]); neither when it did not go through.
  ///
  /// A write based on the version of the record [conflict] carries
  /// ([_resolutionOp]); forced when [force] says so, when that record
  /// carries no version, or when the server turns the write down with that
  /// very version — it cannot match its own versions as the client sends
  /// them back, and would turn down every conditional write (see
  /// [resolve]).
  Future<
    ({
      PushSuccess? done,
      PushConflict? newer,
      Object? error,
      Insertable<dynamic>? pendingWriteBack,
      bool validated,
    })
  >
  _pushResolution(
    Op op,
    Conflict conflict, {
    Map<String, Object?>? merged,
    required bool force,
  }) async {
    Future<
      ({
        PushSuccess? done,
        PushConflict? newer,
        Object? error,
        Insertable<dynamic>? pendingWriteBack,
        bool validated,
      })
    >
    forced() async {
      final (:done, :error, :pendingWriteBack, :validated) = await _forcePush(
        op,
        merged: merged,
      );
      return (
        done: done,
        newer: null,
        error: error,
        pendingWriteBack: pendingWriteBack,
        validated: validated,
      );
    }

    final base = force
        ? null
        : ConflictUtils.extractTimestamp(conflict.serverData);
    if (base == null) return forced();

    final write = _resolutionOp(op, base, merged);
    final answer = await _transport.push([write]);
    final result = [
      for (final item in answer.results)
        if (item.opId == write.opId) item.result,
    ].firstOrNull;
    switch (result) {
      case final PushSuccess success:
        // Prefer the row the server returned: it carries the version the
        // write produced. Merged data still has the version it replaced.
        final prepared = await _prepareOrWriteServerRow(
          op,
          success.serverData ?? merged,
        );
        return (
          done: success,
          newer: null,
          error: null,
          pendingWriteBack: prepared.pendingWriteBack,
          validated: success.serverData != null && prepared.validated,
        );
      // A newer record that cannot be this one's: nothing to resolve
      // against, and the resolution did not go through.
      case final PushConflict newer
          when whyNotTheRow(_tables[op.kind], op.id, newer.serverData) != null:
        return (
          done: null,
          newer: null,
          error: null,
          pendingWriteBack: null,
          validated: false,
        );
      case final PushConflict newer:
        final version = ConflictUtils.extractTimestamp(newer.serverData);
        if (version != null && version.isAtSameMomentAs(base)) return forced();
        return (
          done: null,
          newer: newer,
          error: null,
          pendingWriteBack: null,
          validated: false,
        );
      case PushError(:final error):
        return (
          done: null,
          newer: null,
          error: error,
          pendingWriteBack: null,
          validated: false,
        );
      case _:
        return (
          done: null,
          newer: null,
          error: null,
          pendingWriteBack: null,
          validated: false,
        );
    }
  }

  /// The write that pushes a resolution of [op] — [merged], or what [op]
  /// sends — based on [base], the version of the record the resolution was
  /// made against, under a key of its own.
  ///
  /// Not the op's key: a server that keeps its answers by key, 409s
  /// included, would answer the resolution with the rejection the op got. A
  /// key that names the request — the op, the base, the body — so that the
  /// same resolution sent again after its answer was lost is the same
  /// request to the server, and another resolution is another one.
  Op _resolutionOp(Op op, DateTime base, Map<String, Object?>? merged) {
    final payload = merged ?? (op is UpsertOp ? op.payloadJson : null);
    final opId =
        '${op.opId}:resolve:'
        '${fnv1a32JsonHex([base.toUtc().toIso8601String(), payload])}';
    return switch (op) {
      UpsertOp() => UpsertOp(
        opId: opId,
        kind: op.kind,
        id: op.id,
        localTimestamp: merged == null
            ? op.localTimestamp
            : _config.now().toUtc(),
        payloadJson: payload!,
        baseUpdatedAt: base,
        changedFields: merged == null ? op.changedFields : null,
      ),
      DeleteOp() => DeleteOp(
        opId: opId,
        kind: op.kind,
        id: op.id,
        localTimestamp: op.localTimestamp,
        baseUpdatedAt: base,
      ),
    };
  }

  /// Why a conflict was left unresolved after [rounds] rounds.
  static String _changedMeanwhile(int rounds) =>
      'The record changed on the server again while the conflict was being '
      'resolved, $rounds time(s) in a row; the operation stays queued and the '
      'conflict is resolved again at the next sync, against the record the '
      'server holds then.';

  /// Why a resolution that had to be pushed did not happen. The operation
  /// stays queued and the conflict is tried again at the next sync; without
  /// this event the app heard nothing of it, and the run's counters said
  /// only that there had been a conflict. The push also records it as the
  /// operation's `last_error` — after a resolution the record kept changing
  /// under ([resolve]) as well.
  @internal
  static const forceFailed =
      'The push of the resolution did not go through; the operation stays '
      'queued and the conflict is resolved again at the next sync.';

  /// Why the operation of a conflict nobody can decide is given up
  /// ([_undecided]).
  @internal
  static const givenUp =
      'No conflict resolver provided for manual strategy, and '
      'skipConflictingOps is on: the operation is given up — it leaves the '
      "outbox unsent, and the row takes the server's version unless newer "
      'edits of it are queued.';

  /// Validates/parses [row] for [op] (reusing [preParsed] when available),
  /// either deferring the local-table write back to `PushService`'s single
  /// settlement transaction ([_deferWriteBack]) or writing immediately for
  /// standalone `ConflictService` callers.
  Future<({Insertable<dynamic>? pendingWriteBack, bool validated})>
  _prepareOrWriteServerRow(
    Op op,
    Map<String, Object?>? row, {
    ParsedServerRow? preParsed,
  }) async {
    final tableConfig = _tables[op.kind];
    if (row == null || tableConfig == null) {
      return (pendingWriteBack: null, validated: false);
    }
    final parsed = preParsed ?? parseServerRow(tableConfig, op.id, row);
    if (parsed.unusable != null) {
      return (pendingWriteBack: null, validated: false);
    }
    if (parsed.parseError case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }

    final insertable = parsed.insertable!;
    if (_deferWriteBack) {
      return (pendingWriteBack: insertable, validated: true);
    }
    await _db.transaction(() async {
      final waiting = await _db.queuedEntityIds(
        op.kind,
        [op.id],
        exceptOpIds: [op.opId],
      );
      if (waiting.isNotEmpty) return;
      await _db.into(tableConfig.table).insertOnConflictUpdate(insertable);
    });
    return (pendingWriteBack: null, validated: true);
  }

  /// Force-pushes [op] (or [merged] for an upsert); returns the server's
  /// success or failure error.
  Future<
    ({
      PushSuccess? done,
      Object? error,
      Insertable<dynamic>? pendingWriteBack,
      bool validated,
    })
  >
  _forcePush(Op op, {Map<String, Object?>? merged}) async {
    final Op pushOp;
    if (merged == null) {
      pushOp = op;
    } else {
      if (op is! UpsertOp) {
        return (
          done: null,
          error: null,
          pendingWriteBack: null,
          validated: false,
        );
      }
      pushOp = UpsertOp(
        opId: op.opId,
        kind: op.kind,
        id: op.id,
        localTimestamp: _config.now().toUtc(),
        payloadJson: merged,
      );
    }

    var retries = 0;
    while (retries < _config.maxConflictRetries) {
      if (_cancellation?.isCancelled ?? false) {
        return (
          done: null,
          error: null,
          pendingWriteBack: null,
          validated: false,
        );
      }
      final result = await _transport.forcePush(pushOp);

      if (result is PushSuccess) {
        // Prefer the row the server returned: it carries the version the
        // write produced. The merged data still has the version it replaced.
        final prepared = await _prepareOrWriteServerRow(
          op,
          result.serverData ?? merged,
        );
        return (
          done: result,
          error: null,
          pendingWriteBack: prepared.pendingWriteBack,
          validated: result.serverData != null && prepared.validated,
        );
      }

      if (result is PushConflict) {
        retries++;
        if (retries < _config.maxConflictRetries) {
          if (!await delayWithCancellation(
            _cancellation,
            _config.conflictRetryDelay,
          )) {
            return (
              done: null,
              error: null,
              pendingWriteBack: null,
              validated: false,
            );
          }
        }
        continue;
      }

      return (
        done: null,
        error: result is PushError ? result.error : null,
        pendingWriteBack: null,
        validated: false,
      );
    }
    return (done: null, error: null, pendingWriteBack: null, validated: false);
  }
}

/// What became of one round of a resolution ([ConflictService.resolve]).
sealed class const _Round();

/// Resolved, or given up on until the next sync: [result].
final class const _Settled(final ConflictResolutionResult result)
    extends _Round;

/// Pushed, and answered with a record newer than the one it was made
/// against: the next round resolves against [newer].
final class const _Superseded(final PushConflict newer) extends _Round;
