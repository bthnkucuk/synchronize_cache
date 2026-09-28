import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:docs_example/features/sync/data/switchable_client.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/failures/sync_message.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:web_socket_channel/web_socket_channel.dart';

/// What the sync is doing.
enum SyncActivity {
  /// Nothing; ready.
  idle,

  /// A run is under way.
  syncing,

  /// The last run failed.
  failed,
}

/// What the sync panel shows: the run under way and the last one, what
/// waits in the outbox, and the switches.
@immutable
final class SyncServiceState {
  const new({
    this.activity = SyncActivity.idle,
    this.progress = 0,
    this.pending = 0,
    this.stuck = 0,
    this.lastSync,
    this.autoSync = AutoSyncSettings.off,
    this.autoSyncStartedAt,
    this.pushOnChange = false,
    this.message,
    this.running = const [],
  });

  final SyncActivity activity;

  /// How far the run under way is, 0 to 1.
  final double progress;

  /// Operations waiting in the outbox, stuck ones included.
  final int pending;

  /// Operations that ran out of retries.
  final int stuck;

  /// What the last run did.
  final LastSyncSummary? lastSync;

  /// Automatic sync, as this user set it up on this device.
  final AutoSyncSettings autoSync;

  /// When the automatic sync's timer was started — what the countdown to
  /// the next one is worked out from.
  final DateTime? autoSyncStartedAt;

  /// Whether a change is sent right after it is made.
  final bool pushOnChange;

  /// How the last run somebody asked for went ([SyncRanMessage],
  /// [SyncFailedMessage]), until the screen that shows it clears it
  /// (`SyncService.clearMessage`). Background runs — automatic, live — leave
  /// it alone.
  final Message? message;

  /// The runs this service was asked for that are under way, by what they
  /// are — [SyncService.syncRun], [SyncService.sendNowRun], … — so the
  /// button that started one can show its progress; a run the engine
  /// started by itself is not among them.
  final List<String> running;

  bool get isSyncing => activity == SyncActivity.syncing;

  /// Whether a run of [what] is under way.
  bool runs(String what) => running.contains(what);

  SyncServiceState copyWith({
    SyncActivity? activity,
    double? progress,
    int? pending,
    int? stuck,
    Value<LastSyncSummary?> lastSync = const Value.absent(),
    AutoSyncSettings? autoSync,
    Value<DateTime?> autoSyncStartedAt = const Value.absent(),
    bool? pushOnChange,
    Value<Message?> message = const Value.absent(),
    List<String>? running,
  }) => SyncServiceState(
    activity: activity ?? this.activity,
    progress: progress ?? this.progress,
    pending: pending ?? this.pending,
    stuck: stuck ?? this.stuck,
    lastSync: lastSync.present ? lastSync.value : this.lastSync,
    autoSync: autoSync ?? this.autoSync,
    autoSyncStartedAt: autoSyncStartedAt.present
        ? autoSyncStartedAt.value
        : this.autoSyncStartedAt,
    pushOnChange: pushOnChange ?? this.pushOnChange,
    message: message.present ? message.value : this.message,
    running: running ?? this.running,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncServiceState &&
          other.activity == activity &&
          other.progress == progress &&
          other.pending == pending &&
          other.stuck == stuck &&
          other.lastSync == lastSync &&
          other.autoSync == autoSync &&
          other.autoSyncStartedAt == autoSyncStartedAt &&
          other.pushOnChange == pushOnChange &&
          other.message == message &&
          listEquals(other.running, running);

  @override
  int get hashCode => Object.hash(
    activity,
    progress,
    pending,
    stuck,
    lastSync,
    autoSync,
    autoSyncStartedAt,
    pushOnChange,
    message,
    Object.hashAll(running),
  );

  @override
  String toString() =>
      'SyncServiceState(${activity.name}, $pending pending, $stuck stuck)';
}

/// The sync of one signed-in user: the library's `SyncEngine` over their
/// database, with the REST transport against the backend, and everything
/// the sync panel drives — automatic sync and its countdown, "send right
/// after every change", live updates, the buttons, the stuck list.
///
/// The engine is `createRestSyncEngine`'s, its requests go through the
/// session's client — the user's token on every request, a new one after a
/// `401` (`AuthorizedClient`) — and through the device's [network] switch.
/// Todos stop to ask when they conflict ([conflicts]); notes merge by
/// themselves (`resolveNoteConflict`).
///
/// A run somebody asked for — [sync], [sendNow], [getChanges], [fullResync]
/// — leaves how it went in the state's `message`; nothing here shows it.
/// Every run, and everything the engine reports, goes into the [SyncLog].
final class SyncService extends CubitSignal<SyncServiceState> {
  /// [token] is the `Authorization` header of each request. [client] is
  /// what the requests go through, underneath [network]; without one, a
  /// client of its own. [userId] is whose `/ws` frames wake this sync; with
  /// [liveUpdates] false the feed stays off whatever the settings say, and
  /// [connectLiveFeed] opens its socket (a fake, in tests). [settings] keeps
  /// the panel's switches; `null` in tests that do not care. [extraTables]
  /// are synced beside the todos and the notes, each settling a conflict as
  /// [extraConflictConfigs] says — the conflict-strategy cases' kinds.
  new({
    required this._db,
    required this._backendUrl,
    required this._token,
    required this.todoTable,
    required this.noteTable,
    required this.conflicts,
    required this._log,
    http.Client? client,
    NetworkSwitch? network,
    this._settings,
    String? userId,
    bool liveUpdates = true,
    this._connectLiveFeed,
    this._maxRetries = 1,
    this._maxPushRetries = 5,
    this._requestTimeout = const Duration(seconds: 10),
    DateTime Function()? clock,
    this._extraTables = const [],
    this._extraConflictConfigs = const {},
  }) : network = network ?? NetworkSwitch(),
       _ownsNetwork = network == null,
       _liveUpdatesAllowed = liveUpdates,
       _now = clock ?? DateTime.now,
       super(
         initialState: const SyncServiceState(),
         options: const SignalOptions(name: 'SyncService'),
       ) {
    _client = SwitchableClient(this.network, inner: client);
    _engine = _buildEngine();
    live = LiveUpdates(
      backendUrl: _backendUrl,
      userId: userId,
      onChanged: (kind) => _pullBecauseServerSaidSo({kind}),
      // What changed while the feed was down is not sent again.
      onReconnected: () => _pullBecauseServerSaidSo(kinds),
      log: _log,
      connect: _openFeed,
    );
    // Switching the connection off drops the socket that is open, as losing
    // the network does.
    _stopFollowingNetwork = this.network.state.subscribe((online) {
      if (!online) live.dropConnection();
    });
  }

  /// The kinds this app syncs: the todos, the notes, and the kinds of the
  /// conflict-strategy cases.
  static const kinds = {'todos', 'notes', ...CaseKinds.all};

  /// What the runs the buttons start are called — in the state's
  /// [SyncServiceState.running], in the last run's summary, in the log.
  static const syncRun = 'Sync';
  static const sendNowRun = 'Send now';
  static const getChangesRun = 'Get changes';
  static const fullResyncRun = 'Full resync';

  /// How long [close] waits for a run that is under way.
  static const _closeTimeout = Duration(seconds: 30);

  final AppDatabase _db;
  final Uri _backendUrl;
  final AuthTokenProvider _token;
  final SyncLog _log;
  final SyncSettings? _settings;
  final WebSocketChannel Function(Uri url)? _connectLiveFeed;
  final int _maxRetries;
  final int _maxPushRetries;
  final Duration _requestTimeout;
  final DateTime Function() _now;
  final bool _liveUpdatesAllowed;
  final bool _ownsNetwork;
  final List<SyncableTable<dynamic>> _extraTables;
  final Map<String, TableConflictConfig> _extraConflictConfigs;

  /// The engine's table of todos — the repository writes through it.
  final SyncableTable<Todo> todoTable;

  /// The engine's table of notes.
  final SyncableTable<Note> noteTable;

  /// Where a todo that conflicts waits for the user.
  final ConflictHandler conflicts;

  /// The device's airplane mode — the Sync lab's switch.
  final NetworkSwitch network;

  /// The backend's live change feed.
  late final LiveUpdates live;

  late final SwitchableClient _client;
  late SyncEngine<AppDatabase> _engine;
  StreamSubscription<SyncEvent>? _engineEvents;
  StreamSubscription<int>? _pendingCounts;
  StreamSubscription<int>? _stuckCounts;
  late final void Function() _stopFollowingNetwork;

  /// The engine's events, forwarded: the engine is built again when "send
  /// right after every change" is switched, and a rebuild closes its stream
  /// under anybody listening to it.
  final _events = StreamController<SyncEvent>.broadcast();

  /// Runs under way that this service started — a button, a live update.
  /// Counted, because the engine runs every kind on its own and reports
  /// each: its events alone cannot say when a run of two kinds is over.
  int _requested = 0;

  /// Whether a run the engine started by itself — automatic sync, "send
  /// right after every change" — is under way, as far as its events say.
  bool _background = false;

  /// Completes when nothing is running any more; `null` while nothing is.
  Completer<void>? _idle;

  bool _started = false;
  bool _closed = false;

  /// What the engine does: runs starting and ending, their errors, every
  /// operation pushed or failed, conflicts.
  Stream<SyncEvent> get events => _events.stream;

  /// The retry budget after which an operation is stuck.
  int get maxOutboxTryCount => const SyncConfig().maxOutboxTryCount;

  /// How long the engine waits after a write before pushing it, with "send
  /// right after every change" on: a burst of edits becomes one request.
  Duration get pushDebounce => const SyncConfig().enqueuePushDebounce;

  /// How long until the next automatic sync, or `null` while it is off.
  Duration? timeUntilNextAutoSync([DateTime? now]) => timeUntilNextSync(
    settings: value.autoSync,
    startedAt: value.autoSyncStartedAt,
    now: now ?? _now(),
  );

  /// Starts what follows the outbox, and what this device's settings ask
  /// for — automatic sync, "send right after every change", live updates.
  ///
  /// Not done in the constructor: a live query, a socket or a timer that
  /// starts the moment the service is built cannot be built in a widget
  /// test, and hides the order the app starts things in.
  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    _pendingCounts = _db.watchOutboxCount().listen(
      (count) => _emitState(value.copyWith(pending: count)),
    );
    _stuckCounts = _db
        .watchStuckOutboxCount(minTryCount: maxOutboxTryCount)
        .listen((count) => _emitState(value.copyWith(stuck: count)));

    final settings = _settings;
    final autoSync = await settings?.autoSync() ?? AutoSyncSettings.off;
    final pushOnChange = await settings?.pushOnChange() ?? false;
    final liveUpdates = await settings?.liveUpdates() ?? true;
    if (_closed) return;
    _emitState(value.copyWith(pushOnChange: pushOnChange));
    if (pushOnChange) await _rebuildEngine();
    await live.setEnabled(enabled: _liveUpdatesAllowed && liveUpdates);
    _emitState(
      value.copyWith(
        autoSync: autoSync,
        autoSyncStartedAt: Value(_restartAutoSync(autoSync)),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // The switches
  // ---------------------------------------------------------------------

  /// Automatic sync on or off, and how often; remembered on this device.
  Future<void> setAutoSync(AutoSyncSettings settings) async {
    _emitState(
      value.copyWith(
        autoSync: settings,
        autoSyncStartedAt: Value(_restartAutoSync(settings)),
      ),
    );
    await _settings?.setAutoSync(settings);
    _log.add(
      settings.enabled
          ? 'Automatic sync on, ${describeInterval(settings.interval)}'
          : 'Automatic sync off — changes stay on this device until you '
                'press Send now',
    );
  }

  /// Sends every change right after it is made, or waits for a sync;
  /// remembered on this device.
  Future<void> setPushOnChange({required bool enabled}) async {
    if (value.pushOnChange == enabled) return;
    _emitState(value.copyWith(pushOnChange: enabled));
    await _rebuildEngine();
    await _settings?.setPushOnChange(value: enabled);
    _log.add(
      enabled
          ? 'Every change is now sent about '
                '${pushDebounce.inMilliseconds} ms after you make it'
          : 'Changes now wait for a sync',
    );
  }

  /// Follows the backend's live feed, or stops; remembered on this device.
  Future<void> setLiveUpdates({required bool enabled}) async {
    await live.setEnabled(enabled: enabled && _liveUpdatesAllowed);
    await _settings?.setLiveUpdates(value: enabled);
  }

  // ---------------------------------------------------------------------
  // The buttons
  // ---------------------------------------------------------------------

  /// Pushes what is queued and pulls what changed. [announce] false leaves
  /// the state's message alone, for a caller that says how it went itself
  /// (the app bar's status).
  Future<SyncStats> sync({bool announce = true}) =>
      _run(syncRun, announce: announce);

  /// Push only: delivers what is queued here.
  Future<SyncStats> sendNow() => _run(sendNowRun, pullKinds: const {});

  /// Pull only: fetches what other devices did.
  Future<SyncStats> getChanges() => _run(getChangesRun, pushKinds: const {});

  /// Forgets the cursors and reads everything again ([clearData]: after
  /// emptying the tables).
  ///
  /// Nothing tells the search index about any of this: the rows a pull
  /// writes reach the engine's queue through SQLite triggers.
  Future<SyncStats> fullResync({bool clearData = false}) async {
    const what = fullResyncRun;
    _beginAndEmit(what, announce: true);
    // `fullResync` answers with the totals only. What went wrong on the way
    // — a pulled row this device could not store — is read off the events
    // while it runs, the way `syncRun` reads it for the other buttons.
    SyncErrorInfo? firstError;
    final errors = _engine.events.listen((event) {
      firstError ??= switch (event) {
        SyncErrorEvent(:final errorInfo) ||
        OperationFailedEvent(:final errorInfo) => errorInfo,
        _ => null,
      };
    });
    try {
      final stats = await _engine.fullResync(clearData: clearData);
      final stuck = (await _engine.getStuckOperations()).length;
      _finishAndEmit(what, stats, firstError, stuck, announce: true);
      return stats;
    } on Object catch (error) {
      _failAndEmit(what, error, announce: true);
      rethrow;
    } finally {
      unawaited(errors.cancel());
    }
  }

  /// The operations that ran out of retries.
  Future<List<Op>> stuckOperations() => _engine.getStuckOperations();

  /// Puts the stuck operations back in the queue with a fresh budget.
  Future<void> retryStuck() async {
    await _engine.retryStuckOperations();
    _log.add('Stuck changes put back in the queue');
  }

  /// Throws the stuck operations away, and puts their rows back the way the
  /// server has them — the engine fetches each one; a row the server does
  /// not have is removed. An operation whose row cannot be fetched, without
  /// a connection, is kept.
  Future<void> discardStuck() async {
    await _engine.dropStuckOperations();
    _log.add('Stuck changes discarded', level: SyncLogLevel.warning);
  }

  /// The message was shown.
  void clearMessage() => _emitState(value.copyWith(message: const Value(null)));

  Future<SyncStats> _run(
    String what, {
    Set<String>? pushKinds,
    Set<String>? pullKinds,
    bool announce = true,
    SyncTrigger trigger = SyncTrigger.manual,
  }) async {
    _beginAndEmit(what, announce: announce);
    try {
      final result = await _engine.syncRun(
        pushKinds: pushKinds,
        pullKinds: pullKinds,
        trigger: trigger,
      );
      _finishAndEmit(
        what,
        result.stats,
        result.firstError,
        result.stuckOpsCount,
        announce: announce,
      );
      return result.stats;
    } on Object catch (error) {
      _failAndEmit(what, error, announce: announce);
      rethrow;
    }
  }

  void _beginAndEmit(String what, {required bool announce}) {
    _requested++;
    _settleIdle();
    _emitState(
      value.copyWith(
        activity: SyncActivity.syncing,
        progress: 0,
        message: announce ? const Value(null) : const Value.absent(),
        running: [...value.running, what],
      ),
    );
  }

  /// [SyncServiceState.running] without one run of [what].
  List<String> _without(String what) {
    final running = [...value.running];
    running.remove(what);
    return running;
  }

  void _finishAndEmit(
    String what,
    SyncStats stats,
    SyncErrorInfo? firstError,
    int stuckOps, {
    required bool announce,
  }) {
    final summary = LastSyncSummary(
      what: what,
      at: _now(),
      stats: stats,
      stuckOps: stuckOps,
      firstError: firstError == null ? null : describeFailure(firstError),
    );
    _requested--;
    _settleIdle();
    _log.add(summary.headline);
    _emitState(
      value.copyWith(
        activity: _busy ? SyncActivity.syncing : SyncActivity.idle,
        progress: 1,
        lastSync: Value(summary),
        autoSyncStartedAt: value.autoSync.enabled
            ? Value(value.autoSyncStartedAt ?? _now())
            : const Value.absent(),
        message: announce
            ? Value(SyncRanMessage(summary))
            : const Value.absent(),
        running: _without(what),
      ),
    );
  }

  void _failAndEmit(String what, Object error, {required bool announce}) {
    _requested--;
    _settleIdle();
    _log.add(
      '$what failed: '
      '${describeFailure(SyncErrorInfo.fromError(error)).words}',
      level: SyncLogLevel.error,
    );
    _emitState(
      value.copyWith(
        activity: _busy ? SyncActivity.syncing : SyncActivity.failed,
        message: announce
            ? Value(SyncFailedMessage(error, what: what))
            : const Value.absent(),
        running: _without(what),
      ),
    );
  }

  bool get _busy => _requested > 0 || _background;

  /// Keeps [_idle] in step with what is running; emits nothing.
  void _settleIdle() {
    if (_busy) {
      _idle ??= Completer<void>();
    } else {
      _idle?.complete();
      _idle = null;
    }
  }

  void _emitState(SyncServiceState state) {
    if (!isClosed) emit(state);
  }

  // ---------------------------------------------------------------------
  // The engine
  // ---------------------------------------------------------------------

  SyncEngine<AppDatabase> _buildEngine() {
    final engine = createRestSyncEngine<AppDatabase>(
      db: _db,
      base: _backendUrl,
      token: _token,
      client: _client,
      tables: [todoTable, noteTable, ..._extraTables],
      // An interactive app must answer "Send now" quickly, also when it
      // cannot get through. RestTransport's defaults (5 retries backing off
      // 1 s → 16 s) are meant for unattended background syncs: a tap
      // without a connection would say "Syncing…" for about a minute. The
      // change stays queued either way, and the next sync — automatic, a
      // live update, a tap — tries again.
      maxRetries: _maxRetries,
      backoffMin: const Duration(milliseconds: 250),
      backoffMax: const Duration(seconds: 1),
      requestTimeout: _requestTimeout,
      config: SyncConfig(
        // Todos ask the user; notes, below, settle themselves.
        conflictStrategy: ConflictStrategy.manual,
        conflictResolver: conflicts.resolve,
        maxPushRetries: _maxPushRetries,
        pushOnEnqueue: value.pushOnChange,
      ),
      tableConflictConfigs: {
        ..._extraConflictConfigs,
        // `manual` with an automatic resolver rather than `autoPreserve`,
        // which cannot resolve a conflicting delete — see
        // `resolveNoteConflict`.
        'notes': TableConflictConfig(
          strategy: ConflictStrategy.manual,
          resolver: (conflict) => resolveNoteConflict(conflict, log: _log.add),
        ),
      },
    );
    _engineEvents = engine.events.listen(_handleEvent);
    return engine;
  }

  /// Builds the engine again: the only way to change its `SyncConfig`.
  Future<void> _rebuildEngine() async {
    // A run under way holds the old engine; it finishes first, or its end
    // would land on a disposed one.
    for (var idle = _idle; idle != null; idle = _idle) {
      await idle.future;
    }
    if (_closed) return;
    unawaited(_engineEvents?.cancel());
    _engine
      ..stopAuto()
      ..dispose();
    _engine = _buildEngine();
    if (value.autoSync.enabled) {
      _emitState(
        value.copyWith(
          autoSyncStartedAt: Value(_restartAutoSync(value.autoSync)),
        ),
      );
    }
  }

  /// Starts the engine's automatic sync as [settings] say, and returns when
  /// its timer started — `null` when it is off. Emits nothing.
  DateTime? _restartAutoSync(AutoSyncSettings settings) {
    _engine.stopAuto();
    if (!settings.enabled || _closed) return null;
    _engine.startAuto(interval: settings.interval);
    return _now();
  }

  /// Opens the live feed's socket through the network switch, like every
  /// other request of this device: while it is off, opening one fails the
  /// way it does without a network, and the feed says "reconnecting…" until
  /// it is on again.
  WebSocketChannel _openFeed(Uri url) {
    if (!network.online) {
      throw WebSocketChannelException(
        'No connection (switched off in the Sync lab)',
      );
    }
    return (_connectLiveFeed ?? openLiveFeedSocket)(url);
  }

  /// A pull of [woken], because the server said they changed — or, after
  /// the feed reconnected, because anything may have.
  ///
  /// A run already under way may have pulled before the change, so this one
  /// waits for it instead of being dropped; the feed runs one such pull at a
  /// time.
  Future<void> _pullBecauseServerSaidSo(Set<String> woken) async {
    final pull = woken.intersection(kinds);
    if (pull.isEmpty) return;
    for (var idle = _idle; idle != null && !_closed; idle = _idle) {
      await idle.future;
    }
    if (_closed) return;
    // Named as the run a wake starts: the sync log calls it a live update.
    await _run(
      'Live update',
      pushKinds: const {},
      pullKinds: pull,
      announce: false,
      trigger: SyncTrigger.wake,
    );
  }

  void _handleEvent(SyncEvent event) {
    if (!_events.isClosed) _events.add(event);
    // A run this service started says for itself when it begins and ends;
    // the events speak for the runs the engine starts by itself.
    final background = _requested == 0;
    switch (event) {
      case SyncStarted(:final phase):
        if (background && !_background) {
          _background = true;
          _settleIdle();
          _emitState(
            value.copyWith(activity: SyncActivity.syncing, progress: 0),
          );
        }
        _log.add('Sync ${phase.name} started…', verbose: true);
      case SyncProgress(:final done, :final total):
        if (total > 0) _emitState(value.copyWith(progress: done / total));
      case SyncCompleted():
        if (background && _background) {
          _background = false;
          _settleIdle();
          _emitState(value.copyWith(activity: SyncActivity.idle, progress: 1));
        }
      case SyncErrorEvent(:final phase, :final error):
        if (background && _background) {
          _background = false;
          _settleIdle();
          _emitState(value.copyWith(activity: SyncActivity.failed));
        }
        // The whole text: for a pulled row this device could not store, the
        // engine names the row's id in it, and this line is the only place
        // that says which row never arrived.
        _log.add(_describeSyncError(phase, error), level: SyncLogLevel.error);
      case OperationPushedEvent(
        :final kind,
        :final entityId,
        :final operationType,
      ):
        _log.add('$operationType $kind: $entityId');
      case OperationFailedEvent(:final kind, :final errorInfo):
        _log.add(
          '$kind: ${describeFailure(errorInfo).words}',
          level: SyncLogLevel.warning,
        );
      case CacheUpdateEvent(:final kind, :final upserts, :final deletes):
        _log.add(
          'Cache: $kind - $upserts upserts, $deletes deletes',
          verbose: true,
        );
      case ConflictDetectedEvent(:final conflict):
        _log.add(
          'Conflict: ${conflict.kind}/${conflict.entityId}',
          level: SyncLogLevel.warning,
        );
      case ConflictResolvedEvent(:final conflict, :final resolution):
        _log.add(
          'Resolved: ${conflict.kind}/${conflict.entityId} -> '
          '${resolution.runtimeType}',
        );
      default:
        log(LogTopic.sync, '$event', level: LogLevel.verbose);
    }
  }

  /// A sync error as the sync log shows it: the phase, and all of the text.
  static String _describeSyncError(SyncPhase phase, Object error) {
    final where = switch (phase) {
      SyncPhase.push => 'Push',
      SyncPhase.pull => 'Pull',
    };
    // `exceptionName` rather than `toString`, which adds the cause the
    // message already quotes.
    final text = error is SyncException
        ? '${error.exceptionName}: ${error.message}'
        : '$error';
    return '$where error: $text';
  }

  /// Ends the sync and waits until nothing it started is still running:
  /// automatic sync and the live feed stop, the run under way is let finish,
  /// then the engine goes. The outbox stays as it is: what was queued goes
  /// out at this user's next sync.
  ///
  /// A run waiting for a conflict dialog would never finish: close the
  /// [conflicts] first, so they defer instead of waiting for an answer.
  @override
  Future<void> close() async {
    if (isClosed) return;
    _closed = true;
    _engine.stopAuto();
    _stopFollowingNetwork();
    await live.close();
    // Bounded: every request of a run has its own timeout, so a run still
    // going after this is not going to end by itself.
    await _idle?.future.timeout(_closeTimeout, onTimeout: () {});
    // Stopped at once; what their futures wait for is the streams cleaning
    // up, which a widget test's fake clock may never get to.
    unawaited(_pendingCounts?.cancel());
    unawaited(_stuckCounts?.cancel());
    unawaited(_engineEvents?.cancel());
    _engine.dispose();
    unawaited(_events.close());
    _client.close();
    if (_ownsNetwork) await network.close();
    await super.close();
  }
}
