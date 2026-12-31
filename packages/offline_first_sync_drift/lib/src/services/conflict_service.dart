import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/cancellation.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Result of conflict resolution.
sealed class const ConflictResolutionResult() {
  /// Whether the conflict was resolved.
  bool get resolved;

  /// The resolution that was applied — the strategy's, or the resolver's
  /// answer. With [resolved] false it tells a decision that is still
  /// pending ([DeferResolution]) from one that was made and could not be
  /// pushed. Null when none was made.
  ConflictResolution? get resolution;

  /// Data after resolution.
  Map<String, Object?>? get resultData => null;

  /// The entity as the server holds it after the resolution, when known: the
  /// server's row for `AcceptServer`, the row returned by the force push
  /// otherwise. Its `updated_at` is the version later ops must be based on.
  Map<String, Object?>? get serverData => null;

  /// Whether the conflict settled itself because the server had what the
  /// operation would send already — see
  /// [ConflictResolvedEvent.alreadyOnServer].
  bool get alreadyOnServer => false;

  /// The transport error that kept the resolution push from going through,
  /// when it failed with a [PushError].
  Object? get error => null;
}

/// The conflict was resolved; `PushService` owns outbox acknowledgement,
/// local-table write-back ([writeBackRow]), and queued-op rebasing.
final class const ConflictResolved({
  @override required final ConflictResolution resolution,
  @override final Map<String, Object?>? resultData,
  @override final Map<String, Object?>? serverData,
  @override final bool alreadyOnServer = false,

  /// Local-table write-back insertable to apply inside `PushService`'s
  /// settlement transaction (null when there is nothing to write back).
  @internal final Insertable<dynamic>? writeBackRow,

  /// Parse or conversion error for a discarded conflict whose server row could
  /// not be restored locally.
  @internal final (Object, StackTrace)? writeBackError,
}) extends ConflictResolutionResult {
  @override
  bool get resolved => true;
}

/// The conflict was not resolved (deferred, push failed, superseded past
/// `maxConflictRetries`, or rejected because the server record was unusable).
final class const ConflictUnresolved({
  @override final ConflictResolution? resolution,
  @override final Object? error,

  /// Non-null when the server's conflict record could not be taken for the op.
  @internal final String? rejectedReason,
}) extends ConflictResolutionResult {
  @override
  bool get resolved => false;
}

/// Pure single-path service for sync conflict negotiation.
///
/// Decides and pushes conflict resolutions against [TransportAdapter] without
/// writing to local entity tables directly; `PushService` owns all outbox and
/// entity-table settlement transactions.
///
/// Pass `outbox` so manual conflicts are persisted onto `sync_outbox` right
/// before a resolver dialog is invoked (surviving process death while waiting
/// for user input). When `outbox` is omitted, `PushService` still persists
/// deferred conflicts once [resolve] returns.
@immutable
class const ConflictService({
  required final TransportAdapter _transport,
  required final Map<String, SyncableTable<dynamic>> _tables,
  required final SyncConfig _config,
  required final Map<String, TableConflictConfig> _tableConflictConfigs,
  required final StreamController<SyncEvent> _events,
  final SyncCancellationToken? _cancellation,
  final OutboxService? _outbox,
}) {
  /// Whether this service persists unresolved conflict marks onto `sync_outbox`
  /// before asking a manual resolver.
  @internal
  bool get persistsConflictMarks => _outbox != null;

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

  bool get _hasEventListeners => _events.hasListener;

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
  /// A `manual` conflict without a resolver has nobody to decide it and waits
  /// like a deferred one.
  Future<ConflictResolutionResult> resolve(
    Op op,
    PushConflict serverConflict,
  ) => _resolve(op, serverConflict);

  /// Internal entry point for `PushService` to pass an already-parsed
  /// first-round [ParsedServerRow] without calling `table.fromJson` twice.
  @internal
  Future<ConflictResolutionResult> resolveParsed(
    Op op,
    PushConflict serverConflict,
    ParsedServerRow parsed,
  ) => _resolve(op, serverConflict, firstRoundParsed: parsed);

  Future<ConflictResolutionResult> _resolve(
    Op op,
    PushConflict serverConflict, {
    ParsedServerRow? firstRoundParsed,
  }) async {
    final tableConfig = _tableConflictConfigs[op.kind];
    final strategy = tableConfig?.strategy ?? _config.conflictStrategy;
    final rounds = math.max(1, _config.maxConflictRetries);

    var reported = serverConflict;
    for (var round = 1; ; round++) {
      final parsed = round == 1 && firstRoundParsed != null
          ? firstRoundParsed
          : parseServerRow(_tables[op.kind], op.id, reported.serverData);
      if (parsed.unusable case final why?) {
        return ConflictUnresolved(rejectedReason: why);
      }

      final conflict = _conflictOf(op, reported);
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
        return _settleServerRecord(
          conflict,
          const AcceptServer(),
          parsed,
          alreadyOnServer: true,
        );
      }

      // A delete carries no local data, so there is nothing to merge: the
      // only choices are to delete anyway or to keep what the other side
      // wrote. The merging strategies exist to lose nothing, so the edit
      // survives and the delete is dropped. They used to answer
      // `AcceptMerged`, which cannot be pushed for a delete: the op was
      // reported unresolved, never counted as an attempt, and retried by
      // every sync forever — under `autoPreserve`, the default.
      final FutureOr<ConflictResolution?> rawResolution =
          op is DeleteOp &&
              (strategy == ConflictStrategy.merge ||
                  strategy == ConflictStrategy.autoPreserve)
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
        parsed: parsed,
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
                reason:
                    'The record changed on the server again while the conflict '
                    'was being resolved, $rounds time(s) in a row; the '
                    'operation stays queued and the conflict is resolved again '
                    'at the next sync, against the record the server holds then.',
              ),
            );
          }
          return ConflictUnresolved(resolution: resolution);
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
      if (SyncFields.versionFields.contains(field) ||
          _config.stampFields.contains(field)) {
        continue;
      }
      if (!ConflictUtils.sameValue(field, local[field], server[field])) {
        return false;
      }
    }
    return true;
  }

  /// Settles a conflict with the server's record (either `AcceptServer` or
  /// [_alreadyOnServer]): the row becomes the server's — unless newer
  /// operations of it are queued, which carry the server's row from now on
  /// (`PushService` re-bases them) — and nothing is sent.
  ConflictResolved _settleServerRecord(
    Conflict conflict,
    ConflictResolution resolution,
    ParsedServerRow parsed, {
    bool alreadyOnServer = false,
  }) {
    if (parsed.parseError case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (_hasEventListeners) {
      _events.emit(
        ConflictResolvedEvent(
          conflict: conflict,
          resolution: resolution,
          resultData: conflict.serverData,
          alreadyOnServer: alreadyOnServer,
        ),
      );
    }
    return ConflictResolved(
      resolution: resolution,
      resultData: conflict.serverData,
      serverData: conflict.serverData,
      alreadyOnServer: alreadyOnServer,
      writeBackRow: parsed.insertable,
    );
  }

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
  ) => switch (strategy) {
    ConflictStrategy.serverWins => const AcceptServer(),
    ConflictStrategy.clientWins => const AcceptClient(),
    ConflictStrategy.lastWriteWins => _lastWriteWins(
      conflict,
      tableConfig?.timestampField,
    ),
    ConflictStrategy.merge => AcceptMerged(
      (tableConfig?.mergeFunction ??
          _config.mergeFunction ??
          ConflictUtils.defaultMerge)(conflict.localData, conflict.serverData),
    ),
    ConflictStrategy.manual => switch (tableConfig?.resolver ??
        _config.conflictResolver) {
      final resolver? => _resolveManual(op, conflict, resolver),
      null => null,
    },
    ConflictStrategy.autoPreserve => _autoPreserve(conflict),
  };

  Future<ConflictResolution> _resolveManual(
    Op op,
    Conflict conflict,
    ConflictResolver resolver,
  ) async {
    // Written down right before a manual resolver is asked: that may be a
    // dialog the app is closed over, so the conflict must survive a restart.
    await _persistConflictMark(op, conflict);
    return resolver(conflict);
  }

  static AcceptMerged _autoPreserve(Conflict conflict) {
    final merged = ConflictUtils.preservingMerge(
      conflict.localData,
      conflict.serverData,
      changedFields: conflict.changedFields,
    );
    // Announced with the others, by `_applyResolution`.
    return AcceptMerged(
      merged.data,
      mergeInfo: MergeInfo(
        localFields: merged.localFields,
        serverFields: merged.serverFields,
      ),
    );
  }

  /// The two times that decide lastWriteWins: the values of [field] in the
  /// two records when it names one both carry readably, else the time the
  /// operation was queued and the server's version.
  ConflictResolution _lastWriteWins(Conflict conflict, String? field) {
    var local = conflict.localTimestamp;
    var server = conflict.serverTimestamp;
    if (field != null) {
      final l = tryParseServerTimestamp(conflict.localData[field]);
      final s = tryParseServerTimestamp(conflict.serverData[field]);
      if (l != null && s != null) {
        local = l;
        server = s;
      }
    }
    return local.isAfter(server) ? const AcceptClient() : const AcceptServer();
  }

  /// A conflict nobody can decide — the `manual` strategy without a resolver,
  /// neither the table's nor [SyncConfig.conflictResolver]. It waits for a
  /// decision as a deferred one does, and the next sync meets it again.
  Future<ConflictResolutionResult> _undecided(Op op, Conflict conflict) async {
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
    return const ConflictUnresolved(resolution: DeferResolution());
  }

  /// One round of [resolution]: settled — resolved, or left unresolved until
  /// the next sync — or superseded by a newer record the server answered its
  /// push with ([_pushAndSettle]).
  Future<_Round> _applyResolution(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    required ConflictStrategy strategy,
    required ParsedServerRow parsed,
  }) async {
    switch (resolution) {
      case AcceptServer():
        return _Settled(_settleServerRecord(conflict, resolution, parsed));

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
          return _Settled(
            _settleServerRecord(conflict, const AcceptServer(), parsed),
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
        return _Settled(ConflictUnresolved(resolution: resolution));

      case DiscardOperation():
        // The operation is dropped, and with it its effect on the row: the
        // row becomes the server's version the conflict reported. It used
        // to be left as it was — the dropped edit in a row that looked
        // synced — trusting a later pull to bring the server's version; a
        // pull leaves a row with operations queued alone, so one that ran
        // while this one waited would not bring it again. When the server
        // record cannot be read (`parsed.parseError`), the operation is still
        // dropped and `PushService` reports the error.
        if (_hasEventListeners) {
          _events.emit(
            ConflictResolvedEvent(conflict: conflict, resolution: resolution),
          );
        }
        return _Settled(
          ConflictResolved(
            resolution: resolution,
            serverData: parsed.parseError == null ? conflict.serverData : null,
            writeBackRow: parsed.insertable,
            writeBackError: parsed.parseError,
          ),
        );
    }
  }

  /// Pushes the resolution of [conflict] — [merged], or what [op] sends —
  /// and settles it or returns [_Superseded] when the server answered with a
  /// newer record.
  ///
  /// A write based on the version of the record [conflict] carries
  /// ([_resolutionOp]); forced when [force] says so, when that record
  /// carries no version, or when the server turns the write down with that
  /// very version — it cannot match its own versions as the client sends
  /// them back, and would turn down every conditional write (see
  /// [resolve]).
  Future<_Round> _pushAndSettle(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    required Map<String, Object?> resultData,
    Map<String, Object?>? merged,
    required bool force,
  }) async {
    final base = force
        ? null
        : ConflictUtils.extractTimestamp(conflict.serverData);
    if (base == null) {
      return _forcePush(
        op,
        conflict,
        resolution,
        resultData: resultData,
        merged: merged,
      );
    }
    final write = _resolutionOp(op, base, merged);
    final answer = await _transport.push([write]);
    final result = [
      for (final item in answer.results)
        if (item.opId == write.opId) item.result,
    ].firstOrNull;
    return switch (result) {
      final PushSuccess success => _settledPush(
        op,
        conflict,
        resolution,
        success,
        resultData: resultData,
        merged: merged,
      ),
      // A newer record that cannot be this one's: nothing to resolve
      // against, and the resolution did not go through.
      final PushConflict newer
          when whyNotTheRow(_tables[op.kind], op.id, newer.serverData) !=
              null =>
        _unresolvedPush(conflict, resolution),
      final PushConflict newer =>
        ConflictUtils.extractTimestamp(newer.serverData)
                    ?.isAtSameMomentAs(base) ??
                false
            ? await _forcePush(
                op,
                conflict,
                resolution,
                resultData: resultData,
                merged: merged,
              )
            : _Superseded(newer),
      PushError(:final error) => _unresolvedPush(
        conflict,
        resolution,
        error: error,
      ),
      _ => _unresolvedPush(conflict, resolution),
    };
  }

  _Settled _settledPush(
    Op op,
    Conflict conflict,
    ConflictResolution resolution,
    PushSuccess success, {
    required Map<String, Object?> resultData,
    Map<String, Object?>? merged,
  }) {
    // Prefer the row the server returned: it carries the version the write
    // produced. Merged data still has the version it replaced.
    final row = success.serverData ?? merged;
    Insertable<dynamic>? writeBackRow;
    Map<String, Object?>? canonicalServerData;
    if (row != null) {
      final parsed = parseServerRow(_tables[op.kind], op.id, row);
      if (parsed.unusable == null) {
        if (parsed.parseError case (final error, final stackTrace)) {
          Error.throwWithStackTrace(error, stackTrace);
        }
        canonicalServerData = success.serverData;
        writeBackRow = parsed.insertable;
      }
    }
    if (_hasEventListeners) {
      _events.emit(
        ConflictResolvedEvent(
          conflict: conflict,
          resolution: resolution,
          resultData: resultData,
        ),
      );
    }
    return _Settled(
      ConflictResolved(
        resolution: resolution,
        resultData: resultData,
        serverData: canonicalServerData,
        writeBackRow: writeBackRow,
      ),
    );
  }

  _Settled _unresolvedPush(
    Conflict conflict,
    ConflictResolution resolution, {
    Object? error,
  }) {
    if (_hasEventListeners) {
      _events.emit(
        ConflictUnresolvedEvent(conflict: conflict, reason: forceFailed),
      );
    }
    return _Settled(ConflictUnresolved(resolution: resolution, error: error));
  }

  /// Force-pushes [op] (or [merged] for an upsert) across up to
  /// [SyncConfig.maxConflictRetries] attempts.
  Future<_Settled> _forcePush(
    Op op,
    Conflict conflict,
    ConflictResolution resolution, {
    required Map<String, Object?> resultData,
    Map<String, Object?>? merged,
  }) async {
    final Op pushOp;
    if (merged == null) {
      pushOp = op;
    } else {
      if (op is! UpsertOp) return _unresolvedPush(conflict, resolution);
      pushOp = UpsertOp(
        opId: op.opId,
        kind: op.kind,
        id: op.id,
        localTimestamp: _config.now().toUtc(),
        payloadJson: merged,
      );
    }

    for (var retries = 0; retries < _config.maxConflictRetries;) {
      if (_cancellation?.isCancelled ?? false) break;
      final result = await _transport.forcePush(pushOp);
      if (result is PushSuccess) {
        return _settledPush(
          op,
          conflict,
          resolution,
          result,
          resultData: resultData,
          merged: merged,
        );
      }
      if (result is PushConflict) {
        retries++;
        if (retries < _config.maxConflictRetries &&
            !await delayWithCancellation(
              _cancellation,
              _config.conflictRetryDelay,
            )) {
          break;
        }
        continue;
      }
      return _unresolvedPush(
        conflict,
        resolution,
        error: result is PushError ? result.error : null,
      );
    }
    return _unresolvedPush(conflict, resolution);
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
    final value = [base.toUtc().toIso8601String(), payload];
    String text;
    try {
      text = jsonEncode(value, toEncodable: (object) => '$object');
    } on Object {
      text = '$value';
    }
    final opId = '${op.opId}:resolve:${sha256.convert(utf8.encode(text))}';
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
}

/// What became of one round of a resolution ([ConflictService.resolve]).
sealed class const _Round();

/// Resolved, or left unresolved until the next sync: [result].
final class const _Settled(final ConflictResolutionResult result)
    extends _Round;

/// Pushed, and answered with a record newer than the one it was made
/// against: the next round resolves against [newer].
final class const _Superseded(final PushConflict newer) extends _Round;
