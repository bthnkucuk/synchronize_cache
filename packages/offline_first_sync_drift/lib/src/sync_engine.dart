import 'dart:async';

import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/cancellation.dart';
import 'package:offline_first_sync_drift/src/internal/enqueue_push_scheduler.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/own_kinds.dart';
import 'package:offline_first_sync_drift/src/internal/retry_scheduler.dart';
import 'package:offline_first_sync_drift/src/internal/schema_graph.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/outbox_entry.dart';
import 'package:offline_first_sync_drift/src/services/conflict_service.dart';
import 'package:offline_first_sync_drift/src/services/cursor_service.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/services/pull_service.dart';
import 'package:offline_first_sync_drift/src/services/push_service.dart';
import 'package:offline_first_sync_drift/src/services/stuck_operations_service.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_error.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/sync_run_result.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// Synchronization engine: push → pull with pagination and conflict resolution.
///
/// The core engine that orchestrates the sync process between local database
/// and remote server. Handles:
/// - Pushing local changes from outbox to server
/// - Pulling remote changes with cursor-based pagination
/// - Conflict resolution with multiple strategies
/// - Automatic background sync
///
/// Example:
/// ```dart
/// final engine = SyncEngine(
///   db: database,
///   transport: RestTransport( // offline_first_sync_drift_rest
///     base: Uri.parse('https://api.example.com'),
///     token: () async => 'Bearer ${await auth.token()}',
///   ),
///   tables: [
///     SyncableTable<Todo>(
///       kind: 'todos',
///       table: database.todos,
///       fromJson: Todo.fromJson,
///       toJson: (t) => t.toJson(),
///       toInsertable: (t) => t.toInsertable(),
///     ),
///   ],
/// );
///
/// await engine.sync();
/// ```
///
/// [DB] is a database `with SyncDatabaseMixin`: one without it does not
/// compile (it used to be an [ArgumentError] when the engine was made).
class SyncEngine<DB extends SyncDatabaseMixin>({
  required final DB _db,
  required final TransportAdapter _transport,
  List<SyncableTable<dynamic>> tables = const [],

  /// Kinds that exist only in the outbox — pushed by this engine without a
  /// corresponding local Drift table or pull loop (for example, telemetry,
  /// analytics events, or write-only audit logs).
  ///
  /// Every entry must be non-empty after trimming and distinct from both
  /// other [outboxOnlyKinds] entries and all [tables] kinds.
  Set<String> outboxOnlyKinds = const {},
  final SyncConfig _config = const SyncConfig(),
  Map<String, TableConflictConfig>? tableConflictConfigs,

  /// The user this engine syncs the database for — a stable id of theirs —
  /// when the app names one; null (the default) checks nothing.
  ///
  /// A database keeps one user's queue and cursors: an engine of another
  /// user on it would push the first user's queued changes with its own
  /// credentials, and pull its rows into the first user's tables. Give every
  /// user a database of their own; this makes a mistake in that loud. The
  /// first engine that names an owner claims the database for them
  /// ([SyncDatabaseMixin.claimSyncOwner]); an engine that names anybody else
  /// is refused before it sends or changes anything: [sync], [syncRun],
  /// [fullResync], [fullResyncRun], [resumeConflicts],
  /// [retryStuckOperations], [dropStuckOperations] — and the push after a
  /// write, the automatic sync and the retries, which nobody awaits — throw
  /// a [DatabaseOwnerException], and say so on [events]. The outbox views
  /// read as before. To refuse before a screen shows the database, call
  /// `db.claimSyncOwner(user)` right after opening it.
  ///
  /// An [ArgumentError] when empty.
  final String? owner,
}) {
  this {
    // Before the listener is added: an engine refused here is never used,
    // and nothing would remove it.
    if (owner case '') {
      throw ArgumentError.value(owner, 'owner', 'must not be empty');
    }
    _eventBus.stream.listen(_forwardEvent);
    _enqueuePush.attach();
  }

  final Map<String, SyncableTable<dynamic>> _tables = _buildTablesMap(tables);

  /// The kinds this engine pushes from the outbox without a local Drift table
  /// or pull loop.
  final Set<String> outboxOnlyKinds = _buildOutboxOnlyKinds(
    outboxOnlyKinds,
    tables,
  );
  final Map<String, TableConflictConfig> _tableConflictConfigs =
      tableConflictConfigs ?? {};

  /// Public async broadcast stream exposed by [events].
  final _events = StreamController<SyncEvent>.broadcast();

  /// Internal synchronous bus fed by the engine and its services so
  /// [_reportedRun] observes every [OperationFailedEvent] / [SyncErrorEvent]
  /// synchronously before scheduling retries or building [SyncRunResult],
  /// while external listeners on [events] keep async broadcast delivery.
  final _eventBus = StreamController<SyncEvent>.broadcast(sync: true);
  int _pendingEventDeliveries = 0;
  Completer<void>? _eventsDrained;
  final _cancellation = SyncCancellationToken();

  void _forwardEvent(SyncEvent event) {
    if (_events.isClosed || !_events.hasListener) return;
    _events.add(event);
    if (++_pendingEventDeliveries == 1) {
      scheduleMicrotask(_stepEventDelivery);
    }
  }

  void _stepEventDelivery() {
    if (_pendingEventDeliveries <= 0) return;
    if (--_pendingEventDeliveries > 0) {
      scheduleMicrotask(_stepEventDelivery);
    } else {
      final drained = _eventsDrained;
      _eventsDrained = null;
      if (drained != null && !drained.isCompleted) drained.complete();
    }
  }

  bool _hasExternalEventListeners() => !_events.isClosed && _events.hasListener;

  late final OutboxService _outboxService = OutboxService(_db);
  late final CursorService _cursorService = CursorService(_db);
  late final SyncSchemaGraph _schemaGraph = SyncSchemaGraph(
    db: _db,
    tables: _tables,
  );
  late final PushRetryScheduler _retryScheduler = PushRetryScheduler(
    db: _db,
    config: _config,
    dispatchRetry: (retryKinds) => sync(
      pushKinds: retryKinds,
      pullKinds: const <String>{},
      trigger: SyncTrigger.retry,
    ).then<void>((_) {}, onError: (Object _) {}),
  );
  late final ConflictService<DB> _conflictService = ConflictService<DB>.engine(
    db: _db,
    transport: _transport,
    tables: _tables,
    config: _config,
    tableConflictConfigs: _tableConflictConfigs,
    events: _eventBus,
    cancellation: _cancellation,
    outbox: _outboxService,
    hasEventListeners: _hasExternalEventListeners,
  );
  late final PushService _pushService = PushService.engine(
    db: _db,
    outbox: _outboxService,
    transport: _transport,
    conflictService: _conflictService,
    tables: _tables,
    ownKinds: kinds,
    config: _config,
    events: _eventBus,
    cancellation: _cancellation,
    hasEventListeners: _hasExternalEventListeners,
  );
  late final PullService<DB> _pullService = PullService<DB>(
    db: _db,
    transport: _transport,
    tables: _tables,
    cursorService: _cursorService,
    config: _config,
    events: _eventBus,
    hasEventListeners: _hasExternalEventListeners,
  );

  late final StuckOperationsService<DB> _stuckOperations =
      StuckOperationsService<DB>(
        db: _db,
        outbox: _outboxService,
        transport: _transport,
        tables: _tables,
        ownKinds: kinds,
        config: _config,
        events: _eventBus,
      );
  late final EnqueuePushScheduler _enqueuePush = EnqueuePushScheduler(
    db: _db,
    config: _config,
    push: _pushAfterEnqueue,
    kinds: kinds,
  );

  bool _outboxIndexesEnsured = false;
  Future<void>? _outboxIndexesReady;

  /// The claim of [owner] once it held: read once per engine.
  bool _ownerVerified = false;
  Future<void>? _ownerClaimed;

  /// Claims the database for [owner], or checks that it is theirs — once
  /// per engine, and again after a refusal or a failed read. A refusal is
  /// said on [events] too ([phase]: what the call would have done first),
  /// for the calls nobody awaits. Only with an [owner]: callers check that,
  /// so that an engine without one runs exactly as before.
  Future<void> _checkOwner(String owner, SyncPhase phase) async {
    final claimed = _ownerClaimed ??= _db.claimSyncOwner(owner);
    try {
      await claimed;
      _ownerVerified = true;
    } on Object catch (e, st) {
      if (identical(_ownerClaimed, claimed)) _ownerClaimed = null;
      if (e is DatabaseOwnerException) {
        _eventBus.emit(SyncErrorEvent.of(phase, e, stackTrace: st));
      }
      rethrow;
    }
  }

  /// A database created by an older version of this package has the outbox
  /// without its indexes; create them before the first sync of this engine.
  Future<void> _ensureOutboxIndexes() =>
      _outboxIndexesReady ??= _createOutboxIndexes();

  Future<void> _createOutboxIndexes() async {
    try {
      await _db.ensureSyncIndexes();
      _outboxIndexesEnsured = true;
    } catch (_) {
      // They only make the outbox queries faster: never fail a sync over
      // them, try again with the next one.
      _outboxIndexesReady = null;
    }
  }

  static Map<String, SyncableTable<dynamic>> _buildTablesMap(
    List<SyncableTable<dynamic>> tables,
  ) {
    final map = <String, SyncableTable<dynamic>>{};
    for (final table in tables) {
      final kind = table.kind.trim();
      if (kind.isEmpty) {
        throw ArgumentError.value(
          table.kind,
          'tables.kind',
          'kind must not be empty',
        );
      }
      if (map.containsKey(kind)) {
        throw ArgumentError(
          'Duplicate table kind "$kind". Each SyncableTable kind must be unique.',
        );
      }
      map[kind] = table;
    }
    return map;
  }

  static Set<String> _buildOutboxOnlyKinds(
    Set<String> kinds,
    List<SyncableTable<dynamic>> tables,
  ) {
    if (kinds.isEmpty) return const {};
    final tableKinds = {for (final table in tables) table.kind.trim()};
    final normalized = <String>{};
    for (final raw in kinds) {
      final kind = raw.trim();
      if (kind.isEmpty) {
        throw ArgumentError.value(
          raw,
          'outboxOnlyKinds',
          'kind must not be empty',
        );
      }
      if (tableKinds.contains(kind)) {
        throw ArgumentError(
          'Kind "$kind" is registered in both tables and outboxOnlyKinds. '
          'Each kind must be either table-backed or outbox-only.',
        );
      }
      if (!normalized.add(kind)) {
        throw ArgumentError(
          'Duplicate outbox-only kind "$kind". '
          'Each outboxOnlyKinds entry must be unique.',
        );
      }
    }
    return Set.unmodifiable(normalized);
  }

  /// Stream of sync events for monitoring progress and errors.
  Stream<SyncEvent> get events => _events.stream;

  /// The kinds this engine syncs: its table-backed kinds plus its
  /// [outboxOnlyKinds].
  ///
  /// They are all it pushes. Another engine on the same database — one with
  /// a transport of its own for a kind, say — queues its operations in the
  /// same outbox, and a push of this engine used to take them too: a full
  /// resync of the session's engine sent the readings of a batch engine as
  /// plain `PUT /readings/<id>` (QA N17). A push, a full resync, the push
  /// after a write ([SyncConfig.pushOnEnqueue]), [resumeConflicts] and the
  /// stuck operations ([getStuckOperations], [retryStuckOperations],
  /// [dropStuckOperations]) default to these kinds, and naming a kind
  /// outside them is an [ArgumentError]. The outbox views
  /// ([getOutboxEntries], [watchOutboxEntries], [watchPendingPushCount],
  /// [getUnresolvedConflicts]) read the database's outbox — every engine's,
  /// unless their `kinds` narrow it.
  late final Set<String> kinds = Set.unmodifiable({
    ..._tables.keys,
    ...outboxOnlyKinds,
  });

  /// The kinds this engine may pull: its table-backed kinds when
  /// [SyncConfig.pullEnabled] is true, empty otherwise.
  late final Set<String> pullableKinds = _config.pullEnabled
      ? Set.unmodifiable(_tables.keys)
      : const {};

  /// Whether pulling is enabled on this engine ([SyncConfig.pullEnabled]).
  bool get pullEnabled => _config.pullEnabled;

  /// [requested] when every kind in it is one of [kinds], and [kinds] when
  /// it is `null`; an [ArgumentError] naming the parameter [name] otherwise.
  Set<String> _ownKinds(Set<String>? requested, String name) =>
      ownKindsOf(kinds, requested, name);

  /// Service for managing outbox operations.
  OutboxService get outbox => _outboxService;

  /// Service for managing sync cursors.
  CursorService get cursors => _cursorService;

  /// Operations that used up their retry budget
  /// ([SyncConfig.maxOutboxTryCount]) and are no longer sent, oldest first —
  /// of [kinds] when given.
  ///
  /// Without [limit] you get all of them. That is fine to load at once: an
  /// operation only gets stuck after the server turned it down that many
  /// times (failures that are not its fault, such as no connection, do not
  /// count), so their number is bounded by what failed, not by the size of
  /// the outbox. With [limit], the oldest [limit] of them.
  ///
  /// Only this engine's kinds ([SyncEngine.kinds]): another engine's stuck
  /// operations are that engine's to show, retry or drop.
  Future<List<Op>> getStuckOperations({Set<String>? kinds, int? limit}) =>
      _stuckOperations.getStuck(kinds: kinds, limit: limit);

  /// Gives every stuck operation — of [kinds] when given, of this engine's
  /// kinds otherwise — a new retry budget, so that the next sync sends it
  /// again.
  Future<void> retryStuckOperations({Set<String>? kinds}) async {
    _checkNotDisposed();
    if (!_ownerVerified) {
      if (owner case final owner?) {
        await _checkOwner(owner, SyncPhase.push);
        _checkNotDisposed();
      }
    }
    await _stuckOperations.retry(kinds: kinds);
  }

  /// Drops every stuck operation — of [kinds] when given, of this engine's
  /// kinds otherwise — from the outbox.
  ///
  /// A dropped operation was never applied by the server, but its effect is
  /// still in the local row: the edit that was given up, a row that was
  /// created, a row marked as deleted. With the operation gone nothing would
  /// say so any more — the row would differ from the server while looking
  /// synced, until it happens to change there again. So every affected row is
  /// fetched again and written back (or removed, when the server does not
  /// have it). An operation whose row cannot be fetched right now — no
  /// connection — is **kept**, so that "no operation queued" keeps meaning
  /// "same as the server"; a [SyncErrorEvent] reports it.
  ///
  /// Every stuck row is handled, however many there are: one after the
  /// other, with only a page of them in memory at a time. A row whose fetch
  /// failed is not asked about again by the same call; call this again once
  /// the server can be reached.
  ///
  /// Newer operations of the same row that are still queued — also ones
  /// enqueued while the server was being asked — take over from the dropped
  /// ones instead: they are based on what the dropped ones were based on,
  /// they carry the server's row with their own `changedFields` laid over it
  /// (so the dropped edit does not travel with them), and the local row
  /// becomes the server's with their fields, when every one of them is an
  /// upsert that names its fields. They used to be left as they were, and
  /// the next send met a `409` from this device itself; the dropped edit
  /// went out with them.
  ///
  /// Two cases leave the row as it is: the server's version is one this app
  /// cannot read (reported as a [ParseException]), or the server has no such
  /// row and its table offers no column to find the row by — neither a
  /// single-column primary key nor one named `id`
  /// ([SyncableTable.entityIdColumn]), reported as a [DatabaseException] that
  /// names the table. Both drop the operations as asked. A row the server
  /// does not have keeps its newer operations as they are.
  Future<void> dropStuckOperations({Set<String>? kinds}) async {
    _checkNotDisposed();
    if (!_ownerVerified) {
      if (owner case final owner?) {
        await _checkOwner(owner, SyncPhase.push);
        _checkNotDisposed();
      }
    }
    await _stuckOperations.drop(kinds: kinds);
  }

  Timer? _autoTimer;

  /// Whether [dispose] has been called.
  bool _disposed = false;

  /// Per-kind in-flight sync Futures.
  ///
  /// When [sync] is called for a specific kind that already has a run in
  /// progress, the caller joins the existing Future instead of launching
  /// a duplicate. Different kinds are always run concurrently and
  /// independently.
  /// The run under way for each kind, with what it does: a request that
  /// it covers joins it, one that asks for more waits and then runs the rest.
  final Map<String, _KindRun> _kindRuns = {};

  /// Numbers the runs, for [SyncRunStarted] and [SyncCompleted].
  int _runIds = 0;

  /// Current full-resync run.
  ///
  /// When a full-resync is in progress all concurrent [sync] and [fullResync]
  /// callers share this run and receive the same result.
  _FullResyncRun? _fullResync;

  /// The run of the full resync under way once its steps have begun: how far
  /// it has got, for [_joinResync].
  _Run? _resyncRun;

  /// Whether [dispose] has been called: nothing can be started on this
  /// engine any more, and a handler that wakes up with one — an app that
  /// resumes after signing out — has nothing to do.
  bool get isDisposed => _disposed;

  /// Start automatic periodic synchronization.
  ///
  /// [interval] — time between sync attempts (default: 5 minutes).
  ///
  /// Throws a [StateError] after [dispose]: a timer armed then would fire
  /// into a closed engine for as long as the app lives.
  void startAuto({Duration interval = const Duration(minutes: 5)}) {
    _checkNotDisposed();
    stopAuto();
    _autoTimer = Timer.periodic(interval, (_) {
      // Fire-and-forget: a run that fails has reported itself on [events].
      // Dropping the future turned every failed tick — each one, while the
      // device is offline — into an unhandled asynchronous error.
      unawaited(
        sync(trigger: SyncTrigger.auto)
            .catchError((Object _) => const SyncStats()),
      );
    });
  }

  /// Stop automatic synchronization.
  void stopAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  /// Whether a local write schedules a push of its kind — what
  /// [SyncConfig.pushOnEnqueue] says, until [setPushOnEnqueue] changes it.
  bool get pushOnEnqueue => _enqueuePush.enabled;

  /// Turns [SyncConfig.pushOnEnqueue] on or off for this engine, without
  /// building a new one. [SyncConfig] stays as it was made; this is the one
  /// setting of it an app changes while it runs ("send right after every
  /// change").
  ///
  /// Off, a write no longer schedules a push, and the pushes that were
  /// waiting for their debounce ([SyncConfig.enqueuePushDebounce]) do not
  /// happen. A push that already started finishes. On, the next write
  /// schedules one; what is queued already waits for that write or the next
  /// [sync] — call `sync(pullKinds: const {})` to send it now.
  ///
  /// Throws a [StateError] after [dispose].
  void setPushOnEnqueue(bool enabled) {
    _checkNotDisposed();
    _enqueuePush.enabled = enabled;
    if (!enabled) _retryScheduler.dropRetries();
  }

  /// Perform synchronization.
  ///
  /// [pushKinds] — if specified, push only these entity kinds.
  /// [pullKinds] — if specified, pull only these entity kinds.
  /// Either way only the engine's own kinds ([SyncEngine.kinds]) — naming
  /// another is an [ArgumentError], and without them the queued operations
  /// of another engine on the database are left to that engine.
  ///
  /// [kinds] is a legacy alias that applies the same filter to push and pull.
  /// Use [pushKinds]/[pullKinds] for explicit behavior.
  ///
  /// Concurrent callers for the **same** kind share an in-flight Future and
  /// receive the same result. Callers for **different** kinds run in parallel.
  /// A full-resync (manual or scheduled) is still fully serialised — all
  /// concurrent callers share a single [_fullResyncFuture].
  Future<SyncStats> sync({
    @Deprecated('Use pushKinds/pullKinds instead.') Set<String>? kinds,
    Set<String>? pushKinds,
    Set<String>? pullKinds,
    SyncTrigger trigger = SyncTrigger.manual,
  }) async {
    final (:push, :pull) = _resolveSyncKinds(
      kinds: kinds,
      pushKinds: pushKinds,
      pullKinds: pullKinds,
    );
    return (await _runSync(
      pushKinds: push,
      pullKinds: pull,
      trigger: trigger,
      includeStuckCount: false,
    )).stats;
  }

  /// Perform synchronization and return structured run metadata.
  Future<SyncRunResult> syncRun({
    @Deprecated('Use pushKinds/pullKinds instead.') Set<String>? kinds,
    Set<String>? pushKinds,
    Set<String>? pullKinds,
    SyncTrigger trigger = SyncTrigger.manual,
  }) async {
    final (:push, :pull) = _resolveSyncKinds(
      kinds: kinds,
      pushKinds: pushKinds,
      pullKinds: pullKinds,
    );
    return _runSync(
      pushKinds: push,
      pullKinds: pull,
      trigger: trigger,
      includeStuckCount: true,
    );
  }

  /// Validates and resolves [kinds], [pushKinds], and [pullKinds] into
  /// concrete push/pull sets against [SyncEngine.kinds] and [pullableKinds].
  ({Set<String> push, Set<String> pull}) _resolveSyncKinds({
    required Set<String>? kinds,
    required Set<String>? pushKinds,
    required Set<String>? pullKinds,
  }) {
    if (kinds != null && (pushKinds != null || pullKinds != null)) {
      throw ArgumentError(
        'Do not combine legacy "kinds" with "pushKinds"/"pullKinds".',
      );
    }
    if (kinds != null) _ownKinds(kinds, 'kinds');
    if (pushKinds != null) _ownKinds(pushKinds, 'pushKinds');
    if (pullKinds != null) {
      if (!_config.pullEnabled && pullKinds.isNotEmpty) {
        throw ArgumentError.value(
          pullKinds,
          'pullKinds',
          'Cannot pull when SyncConfig.pullEnabled is false',
        );
      }
      _ownKinds(pullKinds, 'pullKinds');
      final nonPullable = [
        for (final kind in pullKinds)
          if (!pullableKinds.contains(kind)) kind,
      ]..sort();
      if (nonPullable.isNotEmpty) {
        throw ArgumentError.value(
          pullKinds,
          'pullKinds',
          'names outbox-only ${nonPullable.length == 1 ? 'kind' : 'kinds'} '
              'that cannot be pulled: ${nonPullable.join(', ')}',
        );
      }
    }

    return (
      push: pushKinds ?? kinds ?? this.kinds,
      pull:
          pullKinds ??
          (kinds != null ? kinds.intersection(pullableKinds) : pullableKinds),
    );
  }

  /// Reads both global full-resync metadata cursors in one query and clamps
  /// a future `lastFullResync` stamp back to [now] if the device clock stepped
  /// backwards.
  Future<({DateTime? lastFullResync, bool inProgress})> _readFullResyncMeta(
    DateTime now,
  ) async {
    final meta = await _cursorService.getMany(const {
      CursorKinds.fullResync,
      CursorKinds.fullResyncInProgress,
    });
    var last = meta[CursorKinds.fullResync]?.ts;
    if (last != null && last.isAfter(now)) {
      await _cursorService.setLastFullResync(now);
      last = now;
    }
    return (
      lastFullResync: last,
      inProgress: meta.containsKey(CursorKinds.fullResyncInProgress),
    );
  }

  /// Whether [pullKinds] has any configured logical parent dependency
  /// (`SyncConfig.pullParentsByKind`) between two kinds in the same pull set.
  bool _hasConfiguredPullDependencies(Set<String> pullKinds) {
    if (pullKinds.length <= 1 || _config.pullParentsByKind.isEmpty) {
      return false;
    }
    for (final kind in pullKinds) {
      if (SyncSchemaGraph.hasAncestorIn(
        kind,
        _config.pullParentsByKind,
        pullKinds,
      )) {
        return true;
      }
    }
    return false;
  }

  /// Core dispatch: full-resync gate → per-kind incremental.
  Future<SyncRunResult> _runSync({
    required Set<String> pushKinds,
    required Set<String> pullKinds,
    SyncTrigger trigger = SyncTrigger.manual,
    required bool includeStuckCount,
  }) async {
    _checkNotDisposed();
    if (!_ownerVerified) {
      if (owner case final owner?) {
        await _checkOwner(
          owner,
          pushKinds.isEmpty && pullKinds.isNotEmpty
              ? SyncPhase.pull
              : SyncPhase.push,
        );
        _checkNotDisposed();
      }
    }
    if (!_outboxIndexesEnsured) {
      await _ensureOutboxIndexes();
      _checkNotDisposed();
    }

    // 1. If a full resync is already in flight, share it.
    if (_fullResync case final resync?) {
      return _joinResync(
        resync,
        pushKinds,
        pullKinds,
        trigger,
        includeStuckCount: includeStuckCount,
      );
    }

    // 2. If a full resync is due, trigger one (fullResync() manages its own
    //    single-flight [_fullResync] lock). Push-only runs (`pullKinds`
    //    empty — including `pullEnabled: false` and outbox-only engines)
    //    neither trigger a full resync nor touch the global resync cursors.
    if (pullKinds.isNotEmpty) {
      final now = _config.now();
      final (:lastFullResync, :inProgress) = await _readFullResyncMeta(now);
      final needsFullResync =
          lastFullResync == null ||
          now.difference(lastFullResync) >= _config.fullResyncInterval ||
          inProgress;
      _checkNotDisposed();

      if (needsFullResync) {
        return _ensureFullResync(
          reason: FullResyncReason.scheduled,
          clearData: false,
          started: now,
          trigger: trigger,
          includeStuckCount: includeStuckCount,
          pushKinds: pushKinds,
        );
      }

      // A full resync may have started while the cursors were read. From here
      // to the registration of the per-kind runs nothing is awaited, so a full
      // resync that starts later finds them and waits.
      if (_fullResync case final resync?) {
        return _joinResync(
          resync,
          pushKinds,
          pullKinds,
          trigger,
          includeStuckCount: includeStuckCount,
        );
      }
    }

    // 3. Incremental sync.
    final targetKinds = pushKinds.union(pullKinds);
    if (targetKinds.isEmpty) return SyncRunResult.merge(const []);

    final SyncRunResult result;
    final coordinatePull =
        _config.batchMultiKindSync || _hasConfiguredPullDependencies(pullKinds);
    if (!coordinatePull) {
      final results = await Future.wait([
        for (final kind in targetKinds)
          _runForKind(
            kind,
            push: pushKinds.contains(kind),
            pull: pullKinds.contains(kind),
            trigger: trigger,
          ),
      ]);
      result = SyncRunResult.merge(results);
    } else if (targetKinds.length == 1) {
      final kind = targetKinds.single;
      result = await _runForKind(
        kind,
        push: pushKinds.contains(kind),
        pull: pullKinds.contains(kind),
        trigger: trigger,
      );
    } else {
      result = await _runForKinds(
        pushKinds: pushKinds,
        pullKinds: pullKinds,
        trigger: trigger,
      );
    }
    if (!includeStuckCount) return result;
    return _withStuckOpsCount(result);
  }

  /// Attaches this engine's stuck operation count (across all [SyncEngine.kinds],
  /// not only the run's subset) to [result].
  Future<SyncRunResult> _withStuckOpsCount(SyncRunResult result) async {
    if (kinds.isEmpty) return result;
    final stuckOpsCount = await _outboxService.countStuck(
      minTryCount: _config.maxOutboxTryCount,
      kinds: kinds,
    );
    if (stuckOpsCount == result.stuckOpsCount) return result;
    return SyncRunResult(
      push: result.push,
      pull: result.pull,
      stats: result.stats,
      duration: result.duration,
      kindsPushed: result.kindsPushed,
      kindsPulled: result.kindsPulled,
      stuckOpsCount: stuckOpsCount,
      firstError: result.firstError,
    );
  }

  /// A request that meets a full resync under way joins it — one run, no
  /// pull beside the resync's pages (QA WK-3). The resync pushes everything
  /// queued and pulls every kind; what it has done already when the request
  /// arrives, though, it does not do again for it: a write queued after its
  /// push, a wake for a kind whose pull it has begun (the change may have
  /// been made after the page that would have carried it). The request then
  /// waits for the resync and runs that part: the push of its kinds, the
  /// pull of those kinds. It used to be joined and dropped — the write
  /// waited for the next sync, and the change a wake announced for the next
  /// change of its kind.
  Future<SyncRunResult> _joinResync(
    _FullResyncRun resync,
    Set<String> pushKinds,
    Set<String> pullKinds,
    SyncTrigger trigger, {
    required bool includeStuckCount,
  }) {
    final run = _resyncRun;
    final latePush = (run != null && run.pushed)
        ? pushKinds
        : pushKinds.difference(resync.kindsPushed);
    final latePull = run == null
        ? const <String>{}
        : pullKinds.intersection(run.pullStarted);
    if (latePush.isEmpty && latePull.isEmpty) {
      return _joinFullResync(resync, includeStuckCount: includeStuckCount);
    }
    return resync.future.then((first) async {
      _checkNotDisposed();
      final rest = await _runSync(
        pushKinds: latePush,
        pullKinds: latePull,
        trigger: trigger,
        includeStuckCount: includeStuckCount,
      );
      return SyncRunResult.merge([first, rest]);
    });
  }

  Future<SyncRunResult> _joinFullResync(
    _FullResyncRun resync, {
    required bool includeStuckCount,
  }) {
    if (!includeStuckCount) return resync.future;
    final alreadyRequested = resync.needsStuck;
    resync.needsStuck = true;
    if (alreadyRequested || resync.countedStuck) return resync.future;
    return resync.future.then((result) {
      if (resync.countedStuck) return result;
      return _withStuckOpsCount(result);
    });
  }

  /// The run of [kind] a request gets: the one under way, when it does
  /// what the request asks — a push while a push runs, a pull while a pull
  /// runs — or a new one. A run that is under way but does less than asked
  /// (the debounced push after a local write, while a wake asks for a pull)
  /// used to be joined all the same, and the pull never happened; now the
  /// request waits for it and then runs what it did not cover.
  Future<SyncRunResult> _runForKind(
    String kind, {
    required bool push,
    required bool pull,
    required SyncTrigger trigger,
  }) {
    final inFlight = _kindRuns[kind];
    if (inFlight == null) {
      return _startKindRun(kind, push: push, pull: pull, trigger: trigger);
    }
    // A run whose push phase already completed will not push new writes
    // enqueued while its pull phase is in flight.
    final sharedPush = push && inFlight.push && !inFlight.pushed;
    final sharedPull = pull && inFlight.pull;
    final missingPush = push && !sharedPush;
    final missingPull = pull && !sharedPull;
    if (!missingPush && !missingPull) return inFlight.future;
    if (!sharedPush && !sharedPull) {
      // Zero shared phases: wait only for the kind slot to clear (even if the
      // unrelated in-flight run fails) and do not merge its stats into ours.
      return inFlight.future.then<void>((_) {}, onError: (Object _) {}).then((
        _,
      ) {
        _checkNotDisposed();
        return _runForKind(
          kind,
          push: missingPush,
          pull: missingPull,
          trigger: trigger,
        );
      });
    }
    return inFlight.future.then((first) async {
      _checkNotDisposed();
      final rest = await _runForKind(
        kind,
        push: missingPush,
        pull: missingPull,
        trigger: trigger,
      );
      return SyncRunResult.merge([first, rest]);
    });
  }

  Future<SyncRunResult> _runForKinds({
    required Set<String> pushKinds,
    required Set<String> pullKinds,
    required SyncTrigger trigger,
  }) async {
    final targetKinds = pushKinds.union(pullKinds);
    while (true) {
      // Join an in-flight coordinated run when it owns every requested kind:
      // directly if it covers every requested phase, or sharing its active
      // phase (preserving errors/stats) before running the missing phase.
      final first = _kindRuns[targetKinds.first];
      if (first != null &&
          targetKinds.every((k) {
            final run = _kindRuns[k];
            return run != null && identical(run.future, first.future);
          })) {
        final sharesPush =
            pushKinds.isNotEmpty &&
            pushKinds.every((k) {
              final run = _kindRuns[k]!;
              return run.push && !run.pushed;
            });
        final sharesPull =
            pullKinds.isNotEmpty && pullKinds.every((k) => _kindRuns[k]!.pull);
        final missingPush = pushKinds.isNotEmpty && !sharesPush;
        final missingPull = pullKinds.isNotEmpty && !sharesPull;
        if (!missingPush && !missingPull) return first.future;
        if (sharesPush || sharesPull) {
          final firstResult = await first.future;
          _checkNotDisposed();
          final rest = await _runSync(
            pushKinds: missingPush ? pushKinds : const {},
            pullKinds: missingPull ? pullKinds : const {},
            trigger: trigger,
            includeStuckCount: false,
          );
          return SyncRunResult.merge([firstResult, rest]);
        }
      }

      final waiting = <Future<SyncRunResult>>{};
      for (final kind in targetKinds) {
        final inFlight = _kindRuns[kind];
        if (inFlight != null) waiting.add(inFlight.future);
      }
      if (waiting.isEmpty) break;
      await Future.wait([
        for (final future in waiting)
          future.then<void>((_) {}, onError: (Object _) {}),
      ]);
      _checkNotDisposed();
      if (_fullResync case final resync?) {
        return _joinResync(
          resync,
          pushKinds,
          pullKinds,
          trigger,
          includeStuckCount: false,
        );
      }
    }

    return _startKindsRun(
      pushKinds: pushKinds,
      pullKinds: pullKinds,
      trigger: trigger,
    );
  }

  Future<SyncRunResult> _startKindRun(
    String kind, {
    required bool push,
    required bool pull,
    required SyncTrigger trigger,
  }) => _startKindsRun(
    pushKinds: push ? {kind} : const {},
    pullKinds: pull ? {kind} : const {},
    trigger: trigger,
  );

  Future<SyncRunResult> _startKindsRun({
    required Set<String> pushKinds,
    required Set<String> pullKinds,
    required SyncTrigger trigger,
  }) {
    // Register a cleanup before storing so every entry is always removed
    // when the run finishes, even if it throws.
    final targetKinds = pushKinds.union(pullKinds);
    final entries = <String, _KindRun>{};
    late final Future<SyncRunResult> guarded;
    guarded =
        _doSyncRun(
          pushKinds: pushKinds,
          pullKinds: pullKinds,
          trigger: trigger,
          onPushed: () {
            for (final run in entries.values) {
              run.pushed = true;
            }
          },
        ).whenComplete(() {
          // Only remove if the map still holds this exact run, avoiding a
          // race where a new run for the same kind has already been stored.
          for (final kind in targetKinds) {
            if (identical(_kindRuns[kind]?.future, guarded)) {
              _kindRuns.remove(kind);
            }
          }
        });
    for (final kind in targetKinds) {
      final kindRun = _KindRun(
        push: pushKinds.contains(kind),
        pull: pullKinds.contains(kind),
        future: guarded,
      );
      entries[kind] = kindRun;
      _kindRuns[kind] = kindRun;
    }
    return guarded;
  }

  /// Run coordinated push→pull for one or more kinds without the full-resync
  /// gate: all [pushKinds] push together in one batch before any [pullKinds]
  /// pull in FK parent-before-child order, skipping any pull kind blocked by
  /// pending [SyncConfig.pullBlockedByOutboxKinds].
  Future<SyncRunResult> _doSyncRun({
    required Set<String> pushKinds,
    required Set<String> pullKinds,
    required SyncTrigger trigger,
    required void Function() onPushed,
  }) {
    final targetKinds = pushKinds.union(pullKinds);
    return _reportedRun(
      started: _config.now(),
      runId: _runIds++,
      trigger: trigger,
      kindsPushed: pushKinds,
      kindsPulled: pullKinds,
      failure: (e, st) => SyncOperationException(
        targetKinds.length == 1
            ? 'Sync failed for kind=${targetKinds.single}'
            : 'Sync failed for kinds=${targetKinds.join(', ')}',
        phase: 'sync',
        cause: e,
        stackTrace: st,
      ),
      steps: (run) async {
        if (pushKinds.isNotEmpty) {
          await run.push(pushKinds);
          onPushed();
        }
        if (pullKinds.isNotEmpty) {
          final needFk =
              pullKinds.length > 1 ||
              _config.pullBlockedByOutboxKinds.isNotEmpty;
          final fkParents = needFk
              ? (await _schemaGraph.load()).parents
              : const <String, Set<String>>{};
          final parentsByKind = SyncSchemaGraph.mergeParents(
            fkParents,
            _config.pullParentsByKind,
          );
          final ordered = pullKinds.length > 1
              ? SyncSchemaGraph.sortByParents(pullKinds, parentsByKind)
              : pullKinds.toList(growable: false);
          final unblocked = await _schemaGraph.unblockedPullKinds(
            ordered,
            rules: _config.pullBlockedByOutboxKinds,
            maxOutboxTryCount: _config.maxOutboxTryCount,
            parentsByKind: parentsByKind,
          );
          if (unblocked.length > 1) {
            await run.pullEach(unblocked, parentsByKind: parentsByKind);
          } else if (unblocked.isNotEmpty) {
            await run.pull(unblocked.toSet());
          }
        }
      },
    );
  }

  /// Runs [steps] and reports them the way every run is reported: the first
  /// error seen on [events] while it ran, [SyncCompleted] with the totals, a
  /// [SyncErrorEvent] naming the phase that failed, and a [SyncRunResult].
  Future<SyncRunResult> _reportedRun({
    required DateTime started,
    required int runId,
    required SyncTrigger trigger,
    required Set<String> kindsPushed,
    required Set<String> kindsPulled,
    required SyncOperationException Function(Object error, StackTrace st)
    failure,
    required Future<void> Function(_Run run) steps,
    bool Function()? countStuck,
  }) async {
    final run = _Run(
      _pushService,
      _pullService,
      _eventBus,
      runId,
      hasEventListeners: _hasExternalEventListeners,
    );
    final kinds = kindsPushed.union(kindsPulled);
    // What the run's failure names: its kind, when it has one; for a full
    // resync the kind it was pulling when it failed.
    String? failedKind() => kinds.length == 1 ? kinds.single : run.pulling;
    if (_hasExternalEventListeners()) {
      _eventBus.emit(
        SyncRunStarted(
          runId: runId,
          kinds: kinds,
          push: kindsPushed.isNotEmpty,
          pull: kindsPulled.isNotEmpty,
          trigger: trigger,
        ),
      );
    }

    SyncErrorInfo? firstError;
    // The kinds whose push failed for want of a connection or a server:
    // with pushOnEnqueue on, they are tried again by themselves — not before
    // the time the server asked for, when it did.
    final retryKinds = <String>{};
    final notBefore = <String, Duration>{};
    void holdBack(String kind, Duration? after) {
      final held = notBefore[kind];
      if (after != null && (held == null || after > held)) {
        notBefore[kind] = after;
      }
    }

    final sub = _eventBus.stream.listen((event) {
      if (event is OperationFailedEvent &&
          event.errorInfo.isEnvironmental &&
          kindsPushed.contains(event.kind)) {
        retryKinds.add(event.kind);
        holdBack(event.kind, event.errorInfo.retryAfter);
      }
      if (firstError != null) return;
      // This run's own: a run of another kind going at the same time reports
      // on the same stream, and its failure used to be this run's firstError.
      if (event is SyncErrorEvent && event.runId == runId) {
        firstError = event.errorInfo;
      } else if (event is OperationFailedEvent &&
          kindsPushed.contains(event.kind)) {
        firstError = event.errorInfo;
      }
    });

    void scheduleRetries(Object? error) {
      if (error != null && run.phase == SyncPhase.push) {
        final info = SyncErrorInfo.fromError(error);
        if (info.isEnvironmental) {
          retryKinds.addAll(kindsPushed);
          final retryAfter = info.retryAfter;
          if (retryAfter != null) {
            for (final kind in kindsPushed) {
              holdBack(kind, retryAfter);
            }
          }
        }
      }
      _retryScheduler.scheduleRetries(
        kindsPushed,
        retryKinds,
        enabled: _enqueuePush.enabled,
        notBefore: notBefore,
      );
    }

    try {
      await steps(run);

      final stats = run.stats;
      final finished = _config.now();
      if (_hasExternalEventListeners()) {
        _eventBus.emit(
          SyncCompleted(
            finished.difference(started),
            finished,
            stats: stats,
            runId: runId,
            kinds: kinds,
            push: kindsPushed.isNotEmpty,
            pull: kindsPulled.isNotEmpty,
            trigger: trigger,
          ),
        );
      }
      scheduleRetries(null);

      final stuckOpsCount = (countStuck?.call() ?? false)
          ? await _outboxService.countStuck(
              minTryCount: _config.maxOutboxTryCount,
              // The engine's kinds, not only the run's: another engine's
              // stuck operations are not this one's to count.
              kinds: this.kinds,
            )
          : 0;

      if (_pendingEventDeliveries > 0) {
        await (_eventsDrained ??= Completer<void>()).future;
      }

      return SyncRunResult(
        push: run.pushStats,
        pull: PullStats(pulled: run.pulled, errors: run.pullErrors),
        stats: stats,
        duration: finished.difference(started),
        kindsPushed: kindsPushed,
        kindsPulled: kindsPulled.isEmpty
            ? const {}
            : Set.unmodifiable(run.pullStarted),
        stuckOpsCount: stuckOpsCount,
        firstError: firstError,
      );
    } on SyncException catch (e, st) {
      // A full resync's pull reports each kind's failure as it happens, and
      // throws the first of them once every kind had its turn.
      if (!run.reported.contains(e)) {
        _eventBus.emit(
          SyncErrorEvent.of(
            run.phase,
            e,
            stackTrace: st,
            runId: runId,
            kind: failedKind(),
          ),
        );
      }
      scheduleRetries(e);
      rethrow;
    } catch (e, st) {
      final exception = failure(e, st);
      _eventBus.emit(
        SyncErrorEvent.of(
          run.phase,
          exception,
          stackTrace: st,
          runId: runId,
          kind: failedKind(),
        ),
      );
      scheduleRetries(e);
      throw exception;
    } finally {
      // Not awaited: cancelling a subscription of a broadcast stream stops
      // its events at once, and the future it returns completes in the root
      // zone — which a fake-async test never runs, so a sync awaited there
      // never completed.
      unawaited(sub.cancel());
    }
  }

  /// The operations waiting in the outbox — of [kinds] and entity [ids] when
  /// given — in the order they are sent, as an app shows them: what each is,
  /// how often it failed and with what, when it was last tried, whether it
  /// is stuck ([SyncConfig.maxOutboxTryCount]) and when the engine tries it
  /// again by itself ([OutboxEntry.nextAttemptAt]).
  ///
  /// Every operation of a row that is not synced yet is here; a row with
  /// none is the same here and on the server.
  Future<List<OutboxEntry>> getOutboxEntries({
    Set<String>? kinds,
    Set<String>? ids,
  }) async => _retryScheduler.withRetryTimes(
    await _db.getOutboxEntries(
      kinds: kinds,
      ids: ids,
      stuckAt: _config.maxOutboxTryCount,
    ),
  );

  /// [getOutboxEntries] as a stream: a new list whenever an operation is
  /// queued, folded into, taken, failed or acknowledged, and whenever a
  /// retry is scheduled or dropped.
  Stream<List<OutboxEntry>> watchOutboxEntries({
    Set<String>? kinds,
    Set<String>? ids,
  }) => _retryScheduler.watchOutboxEntries(kinds: kinds, ids: ids);

  /// The operations of one row — what an item's "synced / waiting / stuck"
  /// badge follows. Empty when the row is synced.
  Stream<List<OutboxEntry>> watchOutboxEntry(String kind, String id) =>
      watchOutboxEntries(kinds: {kind}, ids: {id});

  /// The conflicts that wait for a decision — of [kinds] when given — with
  /// the server's row as it was when each was detected.
  ///
  /// A conflict is written down with its operation as soon as the push has
  /// it, before the strategy or the resolver is asked; resolving it removes
  /// the mark. What is left are the ones a resolver deferred
  /// ([DeferResolution], or the `manual` strategy without a resolver) and
  /// the ones whose resolver never answered — a dialog the app was closed
  /// over. They survive a restart: after it, this tells which rows wait for
  /// the user ([OutboxEntry.hasUnresolvedConflict] per row), and
  /// [resumeConflicts] asks again.
  Future<List<Conflict>> getUnresolvedConflicts({Set<String>? kinds}) =>
      _db.getUnresolvedConflicts(kinds: kinds);

  /// Pushes the kinds that have conflicts waiting for a decision — of
  /// [kinds] when given — so that each conflict is detected again, against
  /// what the server has now, and handed to the configured strategy or
  /// resolver. Returns the run's result; with nothing to resume, nothing is
  /// sent.
  ///
  /// The push sends everything queued of those kinds, not only the
  /// conflicting operations. Without a connection the conflicts stay as
  /// they were.
  ///
  /// Only the conflicts of this engine's kinds ([SyncEngine.kinds]): another
  /// engine's are that engine's to resume, with its transport and its
  /// strategy.
  Future<SyncRunResult> resumeConflicts({Set<String>? kinds}) async {
    _checkNotDisposed();
    final own = _ownKinds(kinds, 'kinds');
    if (!_ownerVerified) {
      if (owner case final owner?) {
        await _checkOwner(owner, SyncPhase.push);
        _checkNotDisposed();
      }
    }
    final pending = {
      for (final conflict in await getUnresolvedConflicts(kinds: own))
        conflict.kind,
    };
    _checkNotDisposed();
    if (pending.isEmpty) return SyncRunResult.merge(const []);
    return syncRun(pushKinds: pending, pullKinds: const {});
  }

  /// Reactive count of pending operations (excluding stuck by default).
  Stream<int> watchPendingPushCount({
    Set<String>? kinds,
    bool includeStuck = false,
  }) => _outboxService.watchPendingCount(
    kinds: kinds,
    maxTryCountExclusive: includeStuck ? null : _config.maxOutboxTryCount,
  );

  /// Perform a full resynchronization.
  ///
  /// [clearData] — if true, clears local data before pull, apart from the
  /// rows with operations queued (a table without
  /// [SyncableTable.entityIdColumn] is cleared whole).
  /// Default is false — data remains, cursors are reset,
  /// then pull upserts the server's rows on top.
  ///
  /// If a full resync is already in progress, concurrent callers will
  /// receive the same Future and share the result.
  ///
  /// [fullResyncRun] returns the whole [SyncRunResult] instead.
  Future<SyncStats> fullResync({bool clearData = false}) async =>
      (await _runFullResync(
        clearData: clearData,
        includeStuckCount: false,
      )).stats;

  /// [fullResync], answered with the run's [SyncRunResult] — what [syncRun]
  /// is to [sync]: the push and pull counts, the kinds, how long it took,
  /// how many operations are stuck, and the first error it met
  /// ([SyncRunResult.firstError]), without listening to [events] for it.
  ///
  /// Callers at the same time — this, [fullResync], a [sync] that finds a
  /// full resync due — share one run and get the same result.
  Future<SyncRunResult> fullResyncRun({bool clearData = false}) =>
      _runFullResync(clearData: clearData, includeStuckCount: true);

  Future<SyncRunResult> _runFullResync({
    required bool clearData,
    required bool includeStuckCount,
  }) async {
    _checkNotDisposed();
    if (!_config.pullEnabled) {
      throw StateError(
        'Cannot run fullResync when SyncConfig.pullEnabled is false',
      );
    }
    if (!_ownerVerified) {
      if (owner case final owner?) {
        await _checkOwner(owner, SyncPhase.push);
        _checkNotDisposed();
      }
    }
    if (!_outboxIndexesEnsured) {
      await _ensureOutboxIndexes();
      _checkNotDisposed();
    }
    return _ensureFullResync(
      reason: FullResyncReason.manual,
      clearData: clearData,
      started: _config.now(),
      includeStuckCount: includeStuckCount,
    );
  }

  /// A sync that is running when [dispose] is called finishes quietly;
  /// starting one afterwards is a mistake of the caller. It always failed —
  /// with "Cannot add new events after calling close", from the first event
  /// the run tried to report.
  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError(
        'This SyncEngine was disposed; create a new one to keep syncing.',
      );
    }
  }

  /// Internal single-flight wrapper around [_doFullResyncRun].
  ///
  /// Sets [_fullResync] so any concurrent caller (via [_runSync] or
  /// [fullResync]) joins the in-progress run rather than starting a new one.
  Future<SyncRunResult> _ensureFullResync({
    required FullResyncReason reason,
    required bool clearData,
    required DateTime started,
    SyncTrigger trigger = SyncTrigger.manual,
    required bool includeStuckCount,
    Set<String>? pushKinds,
  }) {
    final effectivePushKinds = pushKinds ?? kinds;
    if (_fullResync case final inFlight?) {
      if (clearData && !inFlight.clearData) {
        return inFlight.future.then<void>((_) {}, onError: (Object _) {}).then((
          _,
        ) {
          _checkNotDisposed();
          return _ensureFullResync(
            reason: reason,
            clearData: clearData,
            started: _config.now(),
            trigger: trigger,
            includeStuckCount: includeStuckCount,
            pushKinds: pushKinds,
          );
        });
      }
      if (effectivePushKinds.difference(inFlight.kindsPushed).isNotEmpty) {
        return _joinResync(
          inFlight,
          effectivePushKinds,
          const <String>{},
          trigger,
          includeStuckCount: includeStuckCount,
        );
      }
      return _joinFullResync(inFlight, includeStuckCount: includeStuckCount);
    }

    final slot = _FullResyncRun(
      needsStuck: includeStuckCount,
      kindsPushed: effectivePushKinds,
      clearData: clearData,
    );
    slot.future =
        _doFullResyncRun(
          reason: reason,
          clearData: clearData,
          started: started,
          trigger: trigger,
          slot: slot,
          pushKinds: effectivePushKinds,
        ).whenComplete(() {
          if (identical(_fullResync, slot)) {
            _fullResync = null;
            _resyncRun = null;
          }
        });
    _fullResync = slot;
    return slot.future;
  }

  Future<SyncRunResult> _doFullResyncRun({
    required FullResyncReason reason,
    required bool clearData,
    required DateTime started,
    required SyncTrigger trigger,
    required _FullResyncRun slot,
    required Set<String> pushKinds,
  }) => _reportedRun(
    started: started,
    runId: _runIds++,
    trigger: trigger,
    kindsPushed: pushKinds,
    kindsPulled: pullableKinds,
    countStuck: () {
      if (!slot.needsStuck) return false;
      slot.countedStuck = true;
      return true;
    },
    failure: (e, st) => SyncOperationException(
      'Full resync failed',
      phase: 'fullResync',
      cause: e,
      stackTrace: st,
    ),
    steps: (run) async {
      if (!_outboxIndexesEnsured) {
        await _ensureOutboxIndexes();
      }

      // Per-kind runs that are under way — the debounced push after a
      // local write, a sync of one kind — have taken operations from the
      // outbox and not acknowledged them yet. Pushing now would send those
      // a second time. No new one can start: `_runSync` joins this resync
      // instead.
      while (_kindRuns.isNotEmpty) {
        await Future.wait([
          for (final kindRun in _kindRuns.values.toList())
            kindRun.future.then<void>((_) {}, onError: (Object _) {}),
        ]);
      }

      _resyncRun = run;
      if (_hasExternalEventListeners()) {
        _eventBus.emit(FullResyncStarted(reason));
      }
      // This engine's kinds only: another engine's operations in the same
      // outbox are that engine's to send, with its transport (QA N17).
      if (pushKinds.isNotEmpty) {
        await run.push(pushKinds);
      } else {
        // Mark pushed so callers joining with pushKinds run a follow-up push.
        run.pushed = true;
      }

      if (pullableKinds.isEmpty) return;

      final fk = await _schemaGraph.load();
      final parentsByKind = SyncSchemaGraph.mergeParents(
        fk.parents,
        _config.pullParentsByKind,
      );
      final orderedPullKinds = SyncSchemaGraph.sortByParents(
        pullableKinds,
        parentsByKind,
      );
      final unblockedPullKinds = await _schemaGraph.unblockedPullKinds(
        orderedPullKinds,
        rules: _config.pullBlockedByOutboxKinds,
        maxOutboxTryCount: _config.maxOutboxTryCount,
        parentsByKind: parentsByKind,
      );
      final hadBlockedKinds =
          unblockedPullKinds.length < orderedPullKinds.length;

      // A full resync can be hundreds of requests. Every page it stores
      // moves that kind's cursor, so an interrupted one has not lost
      // anything — as long as the next attempt does not reset the cursors
      // (and wipe the tables) again. It used to: on a connection that
      // drops now and then the resync started over every time and might
      // never finish. `clearData` is an explicit request for a clean
      // slate, so it always starts over; call `fullResync()` without it to
      // continue instead.
      final resuming =
          !clearData && await _cursorService.isFullResyncInProgress();
      if (!resuming) {
        // Reset cursors for all pullable kinds (without touching local rows of
        // blocked kinds) so blocked kinds pull from cursor 0 once unblocked.
        await _db.transaction(() async {
          await _cursorService.resetAll(pullableKinds);

          if (clearData && unblockedPullKinds.isNotEmpty) {
            await _schemaGraph.clearSyncedRows(unblockedPullKinds, fk.incoming);
          }
          await _cursorService.setFullResyncInProgress(
            inProgress: true,
            at: _config.now(),
          );
        });
      }

      // Pull parents before children; defer children whose parent failed so
      // `skipInvalidPulledRows` never skips rows past missing parents.
      if (unblockedPullKinds.isNotEmpty) {
        await run.pullEach(unblockedPullKinds, parentsByKind: parentsByKind);
      }

      // Only mark the full resync complete when no pullable kind was deferred
      // by pending blocker outbox ops; otherwise keep `fullResyncInProgress`
      // so the next sync resumes and pulls the newly unblocked kinds from 0.
      if (!hadBlockedKinds) {
        await _db.transaction(() async {
          await _cursorService.setLastFullResync(_config.now());
          await _cursorService.setFullResyncInProgress(inProgress: false);
        });
      }
    },
  );

  /// What [SyncConfig.pushOnEnqueue] does after a local write.
  void _pushAfterEnqueue(Set<String> kinds) {
    // Fire-and-forget; sync() reports its own errors via the events stream.
    // Restrict to push-only for these kinds so we don't trigger an unwanted
    // pull cycle on every write. Empty pullKinds means "no kinds to pull".
    unawaited(
      sync(
        pushKinds: kinds,
        pullKinds: const <String>{},
        trigger: SyncTrigger.enqueue,
      ).catchError((Object _) => const SyncStats()),
    );
  }

  /// Release resources.
  ///
  /// IMPORTANT: Always call this method when done using the engine
  /// to prevent memory leaks from the event stream controller.
  void dispose() {
    _disposed = true;
    _cancellation.cancel();
    stopAuto();
    _enqueuePush.dispose();
    _retryScheduler.dispose();
    _pendingEventDeliveries = 0;
    final drained = _eventsDrained;
    _eventsDrained = null;
    if (drained != null && !drained.isCompleted) drained.complete();
    _eventBus.close();
    _events.close();
  }
}

/// An in-flight full resync shared across concurrent callers.
final class _FullResyncRun {
  _FullResyncRun({
    required this.needsStuck,
    required this.kindsPushed,
    required this.clearData,
  });

  bool needsStuck;
  final Set<String> kindsPushed;
  final bool clearData;
  bool countedStuck = false;
  late final Future<SyncRunResult> future;
}

/// The progress of one run: which phase it is in and what it has moved so
/// far — what [SyncEngine._reportedRun] needs to report it, also when it
/// fails half way.
class _Run {
  _Run(
    this._pushService,
    this._pullService,
    this._events,
    this.runId, {
    required this._hasEventListeners,
  });

  final PushService _pushService;
  final PullService<SyncDatabaseMixin> _pullService;
  final StreamController<SyncEvent> _events;
  final bool Function() _hasEventListeners;

  /// The run's id, for the events its steps report.
  final int runId;

  var phase = SyncPhase.push;
  var pushStats = const PushStats();
  var pulled = 0;

  /// The pulled rows the run skipped: errors of the run, with the push's.
  var pullErrors = 0;

  /// The kind being pulled, while one is.
  String? pulling;

  /// Whether the push is over, and the kinds whose pull has begun: what a
  /// request that joins this run no longer gets from it.
  var pushed = false;
  final pullStarted = <String>{};

  SyncStats get stats => SyncStats(
    pushed: pushStats.pushed,
    pulled: pulled,
    conflicts: pushStats.conflicts,
    conflictsResolved: pushStats.conflictsResolved,
    errors: pushStats.errors + pullErrors,
  );

  /// Pushes the queued operations of [kinds].
  Future<void> push(Set<String> kinds) async {
    if (_hasEventListeners()) _events.emit(const SyncStarted(SyncPhase.push));
    pushStats = await _pushService.pushAll(kinds: kinds, runId: runId);
    pushed = true;
  }

  Future<void> pull(Set<String> kinds) async {
    phase = SyncPhase.pull;
    if (_hasEventListeners()) _events.emit(const SyncStarted(SyncPhase.pull));
    for (final kind in kinds) {
      pulling = kind;
      pullStarted.add(kind);
      final stats = await _pullService.pullKind(kind, runId: runId);
      pulled += stats.pulled;
      pullErrors += stats.errors;
    }
    pulling = null;
  }

  /// The failures [pullEach] has reported already: the run throws the
  /// first of them, and must not report it a second time.
  final reported = Set<Object>.identity();

  /// Pulls [kinds] one after the other, each on its own — a full resync's
  /// pull. A kind whose pull fails is reported at once ([SyncErrorEvent]
  /// with its kind) and the kinds after it are pulled all the same; once
  /// every kind had its turn, the first failure is thrown.
  ///
  /// The first failure used to end the pull: a kind the server does not
  /// have yet, or one that answers `403` or `5xx` for a while, kept every
  /// kind after it from syncing — on a new device's first sync, and from
  /// the periodic full resync on at every sync, for as long as it failed
  /// (edge-cases round, FA11).
  Future<void> pullEach(
    Iterable<String> kinds, {
    Map<String, Set<String>> parentsByKind = const {},
  }) async {
    phase = SyncPhase.pull;
    if (_hasEventListeners()) _events.emit(const SyncStarted(SyncPhase.pull));
    (Object, StackTrace)? first;
    final failedKinds = <String>{};
    for (final kind in kinds) {
      if (SyncSchemaGraph.hasAncestorIn(kind, parentsByKind, failedKinds)) {
        // Propagate transitively so grandchildren also wait until their
        // ancestors arrive, leaving their cursors untouched for the resume.
        failedKinds.add(kind);
        continue;
      }
      pulling = kind;
      pullStarted.add(kind);
      try {
        final stats = await _pullService.pullKind(kind, runId: runId);
        pulled += stats.pulled;
        pullErrors += stats.errors;
      } on Object catch (e, st) {
        failedKinds.add(kind);
        final error = e is SyncException
            ? e
            : SyncOperationException(
                'Pull failed for kind=$kind',
                phase: 'pull',
                cause: e,
                stackTrace: st,
              );
        _events.emit(
          SyncErrorEvent.of(
            SyncPhase.pull,
            error,
            stackTrace: st,
            runId: runId,
            kind: kind,
          ),
        );
        reported.add(error);
        first ??= (error, st);
      }
    }
    pulling = null;
    if (first case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

/// A run of one kind that is under way: what it does, whether its push phase
/// has already finished, and its future.
final class _KindRun {
  _KindRun({required this.push, required this.pull, required this.future});

  final bool push;
  final bool pull;
  final Future<SyncRunResult> future;
  bool pushed = false;
}
