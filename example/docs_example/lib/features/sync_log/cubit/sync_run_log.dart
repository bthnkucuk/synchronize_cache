import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart'
    show SyncCallNote;
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:uuid/uuid.dart';

/// The runs of the sync log, newest first, and whether the ones kept from
/// before have been read.
@immutable
final class SyncRunLogState {
  const new({this.runs = const [], this.loaded = false});

  static const empty = SyncRunLogState();

  /// Newest first; the ones under way among them.
  final List<SyncRun> runs;

  /// Whether the runs kept in the database have been read.
  final bool loaded;

  /// The run [id], if the log has it.
  SyncRun? byId(String id) {
    for (final run in runs) {
      if (run.id == id) return run;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncRunLogState &&
          other.loaded == loaded &&
          listEquals(other.runs, runs);

  @override
  int get hashCode => Object.hash(loaded, Object.hashAll(runs));

  @override
  String toString() => 'SyncRunLogState(${runs.length} runs)';
}

/// The sync log as runs: every run of the sync, with every record it
/// touched — what `/app/sync-log` lists and its sheet tells, run by run.
///
/// It hears two things. The engine's events ([follow]) say when a run
/// starts and ends (`SyncRunStarted`, `SyncCompleted` with its `runId`),
/// what was sent, what conflicted and how each conflict's strategy settled
/// it. The sync's traffic ([recordWire], from `SyncWire`) says what the
/// events do not carry: what was sent, what the server answered, and how
/// each pulled row differs from the row this device had — and from which
/// device it came. A record is told under the run of its kind that is
/// under way; the engine runs one kind at a time per kind, so there is
/// never more than one.
///
/// The engine runs every kind on its own (one `runId` each); the runs it
/// starts together with the same trigger — the kinds of one "Sync" — are
/// one run of the log. A full resync is one run of every kind. The session
/// has a second engine, of the kinds woken over socket.io (the readings),
/// whose runs its sync tells under ids below zero (`SyncService.wakeRunId`):
/// a run of one engine never joins the other's.
///
/// The last [maxRuns] finished runs are kept, here and in the user's
/// database ([SyncRunStore]), so the log outlives a refresh; each run keeps
/// at most [maxOperations] records and counts the rest.
final class SyncRunLog extends CubitSignal<SyncRunLogState> {
  /// [device] is this device, the "yours" of every run; [maxAttempts] the
  /// retry budget after which a change is stuck (`maxOutboxTryCount`).
  new({
    required this.device,
    this._store,
    this.maxRuns = 50,
    this.maxOperations = 100,
    this.maxAttempts = 5,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       super(
         initialState: SyncRunLogState.empty,
         options: const SignalOptions(name: 'SyncRunLog'),
       );

  /// This device.
  final String device;
  final SyncRunStore? _store;

  /// How many finished runs are kept.
  final int maxRuns;

  /// How many records a run keeps.
  final int maxOperations;

  /// The retry budget of a queued change.
  final int maxAttempts;

  /// How many of the log's lines a run keeps.
  static const maxNotes = 30;

  final DateTime Function() _now;
  static const _ids = Uuid();

  /// The runs under way, oldest first.
  final List<_Run> _open = [];

  /// The finished runs, newest first.
  List<SyncRun> _finished = const [];

  /// The run the engine's runs starting right now join: the engine starts
  /// the kinds of one sync within one turn of the event loop.
  _Run? _starting;

  StreamSubscription<SyncEvent>? _events;
  StreamSubscription<SyncCallNote>? _callNotes;

  /// The sync's calls under way, oldest first: what a run the engine starts
  /// for one of them is called ([SyncRun.what]).
  final List<SyncCallNote> _callsUnderWay = [];
  void Function()? _stopLines;
  bool _loaded = false;
  Future<void>? _loading;
  bool _emitScheduled = false;
  final Set<Future<void>> _saving = {};

  /// Reads the runs kept from before, once; what arrives meanwhile stays.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final store = _store;
    if (store != null) {
      try {
        final stored = await store.load(limit: maxRuns);
        final known = {for (final run in _finished) run.id};
        _finished = _newestFirst([
          ..._finished,
          ...stored.where((run) => !known.contains(run.id)),
        ]);
      } on Object catch (error) {
        log(
          LogTopic.sync,
          'The sync log could not read the runs it kept: $error',
          level: LogLevel.warning,
        );
      }
    }
    _loaded = true;
    _emitNow();
  }

  /// Follows the engine's [events] — the sync's, which outlive a rebuild of
  /// the engine.
  void follow(Stream<SyncEvent> events) {
    unawaited(_events?.cancel());
    _events = events.listen(_onEvent);
  }

  /// Follows the sync's own [calls] — a button, the pull at start, a live
  /// update, the catch-up after connecting — so a run is named for the call
  /// it was made for, not only by its trigger (QA 2026-09-28 F8: the pull
  /// at start was "Get changes — You asked for it").
  void followCalls(Stream<SyncCallNote> calls) {
    unawaited(_callNotes?.cancel());
    _callNotes = calls.listen((note) {
      _callsUnderWay.removeWhere((call) => call.id == note.id);
      if (!note.ended) _callsUnderWay.add(note);
    });
  }

  /// The call under way that a run of [trigger] over [kinds] is for: the
  /// oldest of that trigger that syncs every one of them.
  SyncCallNote? _callFor(SyncTrigger trigger, Set<String> kinds) {
    for (final call in _callsUnderWay) {
      if (call.trigger == trigger && call.kinds.containsAll(kinds)) {
        return call;
      }
    }
    return null;
  }

  /// Keeps the lines [lines] gets while a run is under way, as that run's
  /// notes — the words the sync itself found for what happened.
  void followLines(SyncLog lines) {
    _stopLines?.call();
    var seen = lines.value.isEmpty ? null : lines.value.last;
    _stopLines = lines.state.subscribe((entries) {
      if (entries.isEmpty) {
        seen = null;
        return;
      }
      final at = seen == null
          ? -1
          : entries.lastIndexWhere((entry) => identical(entry, seen));
      for (final entry in entries.skip(at + 1)) {
        _line(entry);
      }
      seen = entries.last;
    });
  }

  /// Forgets the finished runs, here and in the database. A run under way
  /// stays: it is still being told.
  Future<void> clear() async {
    _finished = const [];
    _emitNow();
    await Future.wait([..._saving]);
    try {
      await _store?.clear();
    } on Object catch (error) {
      log(
        LogTopic.sync,
        'The sync log could not forget its runs: $error',
        level: LogLevel.warning,
      );
    }
  }

  // ---------------------------------------------------------------------
  // The traffic
  // ---------------------------------------------------------------------

  /// What `SyncWire` saw of one exchange: told under the run of its kind.
  void recordWire(WireFact fact) {
    if (isClosed) return;
    final found = _runOf(fact.kind);
    if (found == null) return;
    final (run, engineRun) = found;
    engineRun
      ..phase = fact is PullFact ? SyncPhase.pull : SyncPhase.push
      ..lastFailed = fact.failed;
    switch (fact) {
      case PushFact():
        _sent(run, fact);
      case PullFact():
        _pulled(run, fact);
      case FetchFact():
        break;
    }
    _dirty();
  }

  void _sent(_Run run, PushFact fact) {
    final status = fact.status;
    final success = status != null && status >= 200 && status < 300;
    final conflict = const {409, 412, 428}.contains(status);
    final response = fact.response;
    final stored = success ? _record(response) : null;
    final current = conflict
        ? _record(response?['current']) ??
              _record(response?['serverData']) ??
              _record(response)
        : null;
    final error = fact.error;
    final failure = error != null
        ? describeFailure(SyncErrorInfo.fromError(error)).words
        : (fact.failed ? 'The server answered HTTP $status' : null);
    run.upsert(
      _pushKey(fact.kind, fact.entityId, fact.opId),
      maxOperations,
      create: () => SyncRunOperation(
        direction: SyncOpDirection.push,
        kind: fact.kind,
        entityId: fact.entityId,
        outcome: SyncOpOutcome.sending,
        opId: fact.opId,
      ),
      update: (op) {
        if (fact.resolves) {
          // The conflict's status stays the op's: the resolution's own
          // answer shows in what the server stored, or in its failure.
          return op.copyWith(
            forced: fact.forced ? true : null,
            forceKey: fact.forceKey,
            resolveKey: fact.resolveKey,
            accepted: SyncRunOperation.cut(stored),
            requests: op.requests + 1,
            error: failure,
            environmental: error != null ? true : null,
          );
        }
        final queued = fact.queued;
        return op.copyWith(
          title: fact.title ?? _titleOf(fact.sent),
          isDelete: fact.isDelete,
          sent: SyncRunOperation.cut(fact.sent),
          base: fact.base,
          changedFields: queued?.changedFields,
          attempt: queued == null ? null : queued.tryCount + 1,
          maxAttempts: maxAttempts,
          lastError: queued?.lastError,
          requests: op.requests + 1,
          status: status,
          accepted: SyncRunOperation.cut(stored),
          server: SyncRunOperation.cut(current),
          error: failure,
          environmental: error != null ? true : null,
        );
      },
    );
  }

  void _pulled(_Run run, PullFact fact) {
    // This device's own changes coming back — no news (QA round 4, N29).
    final own = fact.ownRows(device);
    if (own > 0) {
      run.counts = run.counts.copyWith(echoes: run.counts.echoes + own);
    }
    // Another device's rows read again as they were here — no news either
    // (QA round 5, CT-2).
    final again = fact.readAgainRows(device);
    if (again > 0) {
      run.counts = run.counts.copyWith(readAgain: run.counts.readAgain + again);
    }
    for (final row in fact.rows) {
      final id = '${row.row['id']}';
      // A delete that arrived is a tombstone of a row this device had and
      // showed; one of a row it never had, or had deleted already, is no
      // news (QA 2026-09-28 F9). Counted here, from every row of the page
      // (a page is at most `SyncWire.maxRowsPerPage`), not from the
      // engine's stored deletes, which include both.
      if (row.row['deleted_at'] != null) {
        final before = row.before;
        run.counts = before == null || _deletedIn(before)
            ? run.counts.copyWith(alreadyGone: run.counts.alreadyGone + 1)
            : run.counts.copyWith(deletions: run.counts.deletions + 1);
      }
      run.upsert(
        _pullKey(fact.kind, id),
        maxOperations,
        create: () => SyncRunOperation(
          direction: SyncOpDirection.pull,
          kind: fact.kind,
          entityId: id,
          outcome: SyncOpOutcome.received,
        ),
        update: (op) => op.copyWith(
          title: _titleOf(row.row) ?? _titleOf(row.before),
          before: SyncRunOperation.cut(row.before),
          pulled: SyncRunOperation.cut(row.row),
          tombstone: row.row['deleted_at'] != null,
          queuedHere: row.queuedHere,
        ),
      );
    }
    if (fact.count > fact.rows.length) {
      run.omitted += fact.count - fact.rows.length;
    }
  }

  // ---------------------------------------------------------------------
  // The events
  // ---------------------------------------------------------------------

  void _onEvent(SyncEvent event) {
    if (isClosed) return;
    try {
      _recordEvent(event);
    } on Object catch (error) {
      log(
        LogTopic.sync,
        'The sync log could not record ${_eventInWords(event)}: $error',
        level: LogLevel.warning,
      );
    }
  }

  void _recordEvent(SyncEvent event) {
    switch (event) {
      case SyncRunStarted():
        _started(event);
      case FullResyncStarted(:final reason):
        for (final run in _open.reversed) {
          if (run.engine.values.any((r) => r.full && !r.ended)) {
            run.fullResync = reason;
            break;
          }
        }
      case SyncCompleted(:final runId?, :final stats):
        final found = _engineRun(runId);
        if (found == null) break;
        final (run, engineRun) = found;
        engineRun
          ..ended = true
          ..stats = stats;
        if (stats != null) run.counts = run.counts.plus(stats);
        _finishIfDone(run);
      case SyncErrorEvent(:final phase, :final error, :final errorInfo):
        _failed(phase, error, errorInfo);
      case OperationPushedEvent(
        :final kind,
        :final entityId,
        :final opId,
        :final operationType,
      ):
        _update(
          kind,
          _pushKey(kind, entityId, opId),
          () => _pushOp(kind, entityId, opId),
          (op) => op.copyWith(
            outcome: switch (op.outcome) {
              SyncOpOutcome.sending ||
              SyncOpOutcome.failed => SyncOpOutcome.sent,
              final outcome => outcome,
            },
            isDelete: operationType == OpType.delete,
          ),
        );
      case OperationFailedEvent(
        :final kind,
        :final entityId,
        :final opId,
        :final errorInfo,
      ):
        final environmental = errorInfo.isEnvironmental;
        _update(
          kind,
          _pushKey(kind, entityId, opId),
          () => _pushOp(kind, entityId, opId),
          (op) => op.copyWith(
            outcome:
                !environmental &&
                    op.attempt != null &&
                    op.attempt! >= maxAttempts
                ? SyncOpOutcome.stuck
                : SyncOpOutcome.failed,
            error: describeFailure(errorInfo).words,
            environmental: environmental,
          ),
        );
      case ConflictDetectedEvent(:final conflict, :final strategy):
        _update(
          conflict.kind,
          _pushKey(conflict.kind, conflict.entityId, conflict.opId),
          () => _pushOp(conflict.kind, conflict.entityId, conflict.opId),
          (op) => op.copyWith(
            outcome: SyncOpOutcome.conflict,
            isDelete: conflict.isDelete,
            sent:
                op.sent ??
                (conflict.isDelete
                    ? null
                    : SyncRunOperation.cut(conflict.localData)),
            server: SyncRunOperation.cut(conflict.serverData),
            changedFields: conflict.changedFields,
            strategy: strategy,
            localTime: conflict.localTimestamp,
            serverTime: conflict.serverTimestamp,
            title:
                op.title ??
                _titleOf(conflict.localData) ??
                _titleOf(conflict.serverData),
          ),
        );
      case ConflictResolvedEvent(
        :final conflict,
        :final resolution,
        :final resultData,
        :final alreadyOnServer,
      ):
        final merge = resolution is AcceptMerged ? resolution.mergeInfo : null;
        // The record is headed with what the row holds now: the version
        // kept — the server's for serverWins and a dropped operation, the
        // merge, or this device's. It was headed with what this device had
        // sent, the value the conflict dropped (QA round 3's N5: "office"
        // over a row that read "team").
        final kept =
            resultData ??
            (resolution is DiscardOperation ? conflict.serverData : null);
        // A conflict whose operation would send what the server has already
        // settles itself — `alreadyOnServer` (package round C, QA round 3's
        // N22) — and is told as that, not as the other device's version kept.
        _update(
          conflict.kind,
          _pushKey(conflict.kind, conflict.entityId, conflict.opId),
          () => _pushOp(conflict.kind, conflict.entityId, conflict.opId),
          (op) => op.copyWith(
            outcome: SyncOpOutcome.resolved,
            resolution: _resolutionName(resolution),
            result: SyncRunOperation.cut(resultData),
            mergedLocal: merge?.localFields,
            mergedServer: merge?.serverFields,
            title: _titleOf(kept),
            alreadyOnServer: alreadyOnServer ? true : null,
          ),
        );
      case ConflictUnresolvedEvent(:final conflict, :final reason):
        _update(
          conflict.kind,
          _pushKey(conflict.kind, conflict.entityId, conflict.opId),
          () => _pushOp(conflict.kind, conflict.entityId, conflict.opId),
          (op) => op.copyWith(
            outcome: SyncOpOutcome.unresolved,
            unresolvedReason: reason,
            resolution: reason == 'Resolution deferred' ? 'deferred' : null,
          ),
        );
      case DataMergedEvent(
        :final kind,
        :final entityId,
        :final localFields,
        :final serverFields,
        :final mergedData,
      ):
        final found = _runOf(kind);
        if (found == null) break;
        final key = found.$1.latestPushKey(kind, entityId);
        if (key == null) break;
        found.$1.upsert(
          key,
          maxOperations,
          create: () => _pushOp(kind, entityId, null),
          update: (op) => op.copyWith(
            mergedLocal: localFields,
            mergedServer: serverFields,
            result: SyncRunOperation.cut(mergedData),
          ),
        );
      case PullPageProcessedEvent(:final kind, :final pageSize):
        _runOf(kind)?.$1.pages.add(SyncRunPage(kind, pageSize));
      default:
        return;
    }
    _dirty();
  }

  void _started(SyncRunStarted event) {
    // An engine built again numbers its runs from 0 once more: a number
    // still open belongs to the engine that went, and its run is over.
    final stale = _engineRun(event.runId);
    if (stale != null) {
      stale.$2.ended = true;
      _finishIfDone(stale.$1);
    }
    final full = event.kinds.length > 1;
    var run = _starting;
    if (run == null ||
        run.trigger != event.trigger ||
        full ||
        run.full ||
        event.kinds.any(run.kinds.contains) ||
        !run.ofEngineOf(event.runId)) {
      run = _Run(
        id: _ids.v7(),
        trigger: event.trigger,
        what: _callFor(event.trigger, event.kinds)?.what,
        startedAt: _now().toUtc(),
      );
      _open.add(run);
      final starting = _starting = run;
      // The kinds of one sync start within one turn: a run that starts
      // later is a run of its own.
      Timer.run(() {
        if (identical(_starting, starting)) _starting = null;
      });
    }
    run.engine[event.runId] = _EngineRun(
      event.kinds,
      push: event.push,
      pull: event.pull,
      full: full,
    );
  }

  void _failed(SyncPhase phase, Object error, SyncErrorInfo info) {
    final text = error is SyncException ? error.message : '$error';
    final skipped = _skippedRow.firstMatch(text);
    if (skipped != null) {
      final kind = skipped.group(1)!;
      final id = skipped.group(2);
      final found = _runOf(kind);
      if (found == null) return;
      final run = found.$1;
      run.counts = run.counts.copyWith(skipped: run.counts.skipped + 1);
      if (id != null) {
        run.upsert(
          _pullKey(kind, id),
          maxOperations,
          create: () => SyncRunOperation(
            direction: SyncOpDirection.pull,
            kind: kind,
            entityId: id,
            outcome: SyncOpOutcome.skipped,
          ),
          update: (op) =>
              op.copyWith(outcome: SyncOpOutcome.skipped, error: text),
        );
      }
      return;
    }
    final found = _failing(phase, text);
    if (found == null) return;
    final (run, engineRun) = found;
    engineRun
      ..ended = true
      ..failed = true;
    run.error ??= describeFailure(info).words;
    _finishIfDone(run);
  }

  /// The run under way whose failure [text] reports: the kind it names,
  /// else the one whose last exchange in [phase] failed, else the latest.
  (_Run, _EngineRun)? _failing(SyncPhase phase, String text) {
    final open = [
      for (final run in _open.reversed)
        for (final engineRun in run.engine.values.toList().reversed)
          if (!engineRun.ended) (run, engineRun),
    ];
    if (open.isEmpty) return null;
    final named = RegExp(r'kind=(\w+)').firstMatch(text)?.group(1);
    return open
            .where((it) => named != null && it.$2.kinds.contains(named))
            .firstOrNull ??
        open
            .where((it) => it.$2.lastFailed && it.$2.phase == phase)
            .firstOrNull ??
        open.where((it) => it.$2.lastFailed).firstOrNull ??
        open.where((it) => it.$2.phase == phase).firstOrNull ??
        open.first;
  }

  void _update(
    String kind,
    String key,
    SyncRunOperation Function() create,
    SyncRunOperation Function(SyncRunOperation op) update,
  ) {
    final found = _runOf(kind);
    if (found == null) return;
    found.$1.upsert(key, maxOperations, create: create, update: update);
  }

  SyncRunOperation _pushOp(String kind, String entityId, String? opId) =>
      SyncRunOperation(
        direction: SyncOpDirection.push,
        kind: kind,
        entityId: entityId,
        outcome: SyncOpOutcome.sending,
        opId: opId,
      );

  /// A line of the sync log, as a note of the run under way — when it says
  /// more than the run's records already do.
  void _line(SyncLogEntry entry) {
    if (_open.isEmpty || _mechanical.any(entry.message.startsWith)) return;
    final run = _open.last;
    if (run.notes.length < maxNotes) {
      run.notes.add(entry.message);
      _dirty();
    }
  }

  /// The latest run under way of [kind], and its engine run.
  (_Run, _EngineRun)? _runOf(String kind) {
    for (final run in _open.reversed) {
      for (final engineRun in run.engine.values.toList().reversed) {
        if (!engineRun.ended && engineRun.kinds.contains(kind)) {
          return (run, engineRun);
        }
      }
    }
    return null;
  }

  (_Run, _EngineRun)? _engineRun(int runId) {
    for (final run in _open) {
      final engineRun = run.engine[runId];
      if (engineRun != null && !engineRun.ended) return (run, engineRun);
    }
    return null;
  }

  void _finishIfDone(_Run run) {
    if (!run.engine.values.every((engineRun) => engineRun.ended)) return;
    _open.remove(run);
    if (identical(_starting, run)) _starting = null;
    final finished = run.finish(_now().toUtc(), device);
    // A push of the engine's own — after a change, or its retry — that
    // found nothing queued (a button took it first) did nothing: it is no
    // run of the log. It said "sent" of nothing (QA 2026-09-28 F19).
    if (_didNothing(finished)) {
      _dirty();
      return;
    }
    _finished = _newestFirst([finished, ..._finished]);
    _save(finished);
    _dirty();
  }

  void _save(SyncRun run) {
    final store = _store;
    if (store == null) return;
    late final Future<void> saving;
    saving = store
        .save(run, keep: maxRuns)
        .then<void>(
          (_) {},
          onError: (Object error) => log(
            LogTopic.sync,
            'The sync log could not keep a run: $error',
            level: LogLevel.warning,
          ),
        )
        .whenComplete(() => _saving.remove(saving));
    _saving.add(saving);
  }

  /// Whether [run] is a push of the engine's own that touched nothing.
  static bool _didNothing(SyncRun run) =>
      (run.trigger == SyncTrigger.enqueue ||
          run.trigger == SyncTrigger.retry) &&
      run.what == null &&
      run.operations.isEmpty &&
      run.omitted == 0 &&
      run.pages.isEmpty &&
      run.error == null &&
      run.counts == SyncRunCounts.zero;

  List<SyncRun> _newestFirst(List<SyncRun> runs) {
    final sorted = [...runs]
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return sorted.length <= maxRuns ? sorted : sorted.sublist(0, maxRuns);
  }

  /// Emits once for everything that happened in this turn: a page of a
  /// pull is hundreds of facts.
  void _dirty() {
    if (_emitScheduled || isClosed) return;
    _emitScheduled = true;
    Timer.run(_emitNow);
  }

  void _emitNow() {
    _emitScheduled = false;
    if (isClosed) return;
    final open = [for (final run in _open.reversed) run.snapshot(device)];
    emit(
      SyncRunLogState(
        runs: List.unmodifiable([...open, ..._finished]),
        loaded: _loaded,
      ),
    );
  }

  /// What the log has now, at once — for tests, which do not wait a turn.
  void flush() => _emitNow();

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_events?.cancel());
    unawaited(_callNotes?.cancel());
    _stopLines?.call();
    // A run still under way when the session ends — its engine went with
    // it — ends here, as far as it got.
    for (final run in [..._open]) {
      for (final engineRun in run.engine.values) {
        engineRun.ended = true;
      }
      run.error ??= 'The session ended while it ran';
      _finishIfDone(run);
    }
    await Future.wait([..._saving]);
    await super.close();
  }

  /// Whether [row], as this device had it, was deleted here already.
  static bool _deletedIn(Map<String, Object?> row) =>
      row['deleted_at'] != null ||
      row['deletedAt'] != null ||
      row['deleted_at_local'] != null ||
      row['deletedAtLocal'] != null;

  static String _pushKey(String kind, String id, String? opId) =>
      'push|$kind|$id|${opId ?? ''}';

  static String _pullKey(String kind, String id) => 'pull|$kind|$id';

  static String _resolutionName(ConflictResolution resolution) =>
      switch (resolution) {
        AcceptServer() => 'server',
        AcceptClient() => 'client',
        AcceptMerged() => 'merged',
        DeferResolution() => 'deferred',
        DiscardOperation() => 'discarded',
      };

  static Map<String, Object?>? _record(Object? value) =>
      value is Map &&
          (value.containsKey('id') || value.containsKey('updated_at'))
      ? value.cast<String, Object?>()
      : null;

  static String? _titleOf(Map<String, Object?>? record) =>
      (record?['title'] ?? record?['name']) as String?;

  /// `Skipped a pulled "todos" row (id 42) that could not be stored: …`
  static final _skippedRow = RegExp(
    r'Skipped a pulled "([^"]+)" row(?: \(id ([^)]*)\))?',
  );

  /// The lines that only say what the run's records say better.
  static const _mechanical = [
    'Sync push started',
    'Sync pull started',
    'Cache: ',
    'upsert ',
    'delete ',
    'Resolved: ',
    'Conflict: ',
    'Woken by the server',
    'Woken by this device',
  ];
}

/// A run of the log under way: the engine's runs it groups, and what they
/// have told so far.
final class _Run {
  new({
    required this.id,
    required this.trigger,
    required this.startedAt,
    this.what,
  });

  final String id;
  final SyncTrigger trigger;

  /// What the sync called the call it was made for, if any.
  final String? what;
  final DateTime startedAt;

  /// The engine's runs, by `runId`, in the order they started.
  final Map<int, _EngineRun> engine = {};

  FullResyncReason? fullResync;
  SyncRunCounts counts = SyncRunCounts.zero;
  String? error;
  final List<SyncRunOperation> operations = [];
  final Map<String, int> _index = {};
  int omitted = 0;
  final List<SyncRunPage> pages = [];
  final List<String> notes = [];

  Set<String> get kinds => {
    for (final engineRun in engine.values) ...engineRun.kinds,
  };

  bool get full => engine.values.any((engineRun) => engineRun.full);

  /// Whether the run [runId] is of the engine this run's are of: the
  /// session's numbers its runs from 0, the one of the kinds woken over
  /// socket.io is told below zero (`SyncService.wakeRunId`).
  bool ofEngineOf(int runId) =>
      engine.keys.every((id) => id.isNegative == runId.isNegative);

  /// Changes the record [key] with [update] — made with [create] first,
  /// when it is not there yet and the run has room for it.
  void upsert(
    String key,
    int maxOperations, {
    required SyncRunOperation Function() create,
    required SyncRunOperation Function(SyncRunOperation op) update,
  }) {
    final at = _index[key];
    if (at != null) {
      operations[at] = update(operations[at]);
      return;
    }
    if (operations.length >= maxOperations) {
      omitted++;
      return;
    }
    _index[key] = operations.length;
    operations.add(update(create()));
  }

  /// The key of the latest push of [kind]/[entityId], if there is one.
  String? latestPushKey(String kind, String entityId) {
    final prefix = 'push|$kind|$entityId|';
    String? found;
    for (final key in _index.keys) {
      if (key.startsWith(prefix)) found = key;
    }
    return found;
  }

  SyncRun snapshot(String device, {DateTime? endedAt}) => SyncRun(
    id: id,
    trigger: trigger,
    what: what,
    kinds: kinds,
    push: engine.values.any((engineRun) => engineRun.push),
    pull: engine.values.any((engineRun) => engineRun.pull),
    startedAt: startedAt,
    device: device,
    fullResync: fullResync,
    endedAt: endedAt,
    counts: counts,
    error: error,
    operations: List.unmodifiable(operations),
    omitted: omitted,
    pages: List.unmodifiable(pages),
    notes: List.unmodifiable(notes),
  );

  /// The run as it ended at [at]: the counts of engine runs that failed
  /// before they could give theirs made up from their records, and every
  /// record still waiting for an answer given what the traffic said.
  SyncRun finish(DateTime at, String device) {
    for (final engineRun in engine.values.where((r) => r.stats == null)) {
      final mine = operations.where((op) => engineRun.kinds.contains(op.kind));
      counts = counts.copyWith(
        sent:
            counts.sent +
            mine.where((op) => op.outcome == SyncOpOutcome.sent).length,
        received:
            counts.received +
            mine.where((op) => op.direction == SyncOpDirection.pull).length,
        conflicts:
            counts.conflicts + mine.where((op) => op.strategy != null).length,
        resolved:
            counts.resolved +
            mine.where((op) => op.outcome == SyncOpOutcome.resolved).length,
        errors:
            counts.errors +
            (engineRun.failed ? 1 : 0) +
            mine
                .where(
                  (op) =>
                      op.outcome == SyncOpOutcome.failed ||
                      op.outcome == SyncOpOutcome.stuck,
                )
                .length,
      );
    }
    // A resolution written onto the server — forced, or based on the
    // version the conflict reported — was sent: the engine counts it as
    // resolved, not pushed, and the header said "0 sent" of a `200 PUT`
    // (QA 2026-09-28 F16).
    final forced = operations
        .where(
          (op) => (op.forced || op.resolveKey != null) && op.accepted != null,
        )
        .length;
    if (forced > 0) counts = counts.copyWith(sent: counts.sent + forced);
    for (var i = 0; i < operations.length; i++) {
      final op = operations[i];
      final status = op.status;
      operations[i] = switch (op.outcome) {
        SyncOpOutcome.sending => op.copyWith(
          outcome: status != null && status >= 200 && status < 300
              ? SyncOpOutcome.sent
              : SyncOpOutcome.failed,
        ),
        SyncOpOutcome.conflict => op.copyWith(
          outcome: SyncOpOutcome.unresolved,
        ),
        _ => op,
      };
    }
    return snapshot(device, endedAt: at);
  }
}

/// One of the engine's runs within a run of the log.
final class _EngineRun {
  new(this.kinds, {required this.push, required this.pull, required this.full});

  final Set<String> kinds;
  final bool push;
  final bool pull;

  /// Whether it is a full resync: the engine runs every kind in one run
  /// only for that.
  final bool full;

  bool ended = false;
  bool failed = false;
  SyncStats? stats;

  /// The phase of its last exchange, and whether that one failed — what a
  /// failure the engine reports without a kind is matched by.
  SyncPhase? phase;
  bool lastFailed = false;
}

/// [event] in words: the engine's events say themselves, but for the two
/// with no words of their own, which would read `Instance of '…'` (QA round
/// 4, N28).
String _eventInWords(SyncEvent event) => switch (event) {
  PullPageProcessedEvent() => 'a pulled page',
  PushBatchProcessedEvent() => 'a pushed batch',
  _ => '$event',
};
