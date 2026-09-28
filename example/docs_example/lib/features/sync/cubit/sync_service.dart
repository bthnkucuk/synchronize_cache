import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart' show counted;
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

  /// Nothing runs but what waits for the user: a todo's conflict, asked in
  /// its dialog. Nothing else waits for it — the buttons work, other kinds
  /// sync and live updates of other kinds arrive.
  waiting,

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

  /// Whether a run is doing something: the buttons wait for it. A run that
  /// only waits for the user's decision ([SyncActivity.waiting]) holds
  /// nothing up.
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
/// The engine is `createRestSyncEngine`'s: the user's token on every
/// request, and a request answered `401` sent again at once with a new one
/// (`RestTransport.refreshToken`); its requests go through the device's
/// [network] switch.
/// Todos stop to ask when they conflict ([conflicts]); notes merge by
/// themselves (`resolveNoteConflict`).
///
/// A run somebody asked for — [sync], [sendNow], [getChanges], [fullResync]
/// — leaves how it went in the state's `message`; nothing here shows it.
/// Every run, and everything the engine reports, goes into the [SyncLog].
///
/// ### What is running
///
/// The engine names every run on its events: [SyncRunStarted] with a
/// `runId`, its kinds and phases and what started it (`trigger`), and the
/// [SyncCompleted] that ends it carries the same `runId`. The service
/// follows the runs by that name — the ones it asked for (a button, a live
/// update, the automatic sync, conflicts taken up again) and the ones the
/// engine starts by itself (the push after a write, `SyncTrigger.enqueue`,
/// and its retry, `SyncTrigger.retry`) alike — and each of its own calls
/// until its future completes. It is syncing while any of them is under
/// way; nothing is guessed from which run happened to report last.
///
/// A run that fails ends with a [SyncErrorEvent] that does not carry its
/// `runId`. The service's own calls know their end from their future, and
/// with it the runs they were made over; that is why the automatic sync is
/// a timer of the service's own ([setAutoSync]) and not the engine's
/// `startAuto`, whose failed runs would say nothing about which one ended.
/// What is left — the engine's pushes after a write, which fail only when
/// something is very wrong, since a failed operation is counted, not
/// thrown — ends with its `SyncCompleted`, with the next run of its kind
/// (the engine runs a kind one run at a time), or with a failure while it
/// is the only one of its kind under way.
final class SyncService extends CubitSignal<SyncServiceState> {
  /// [token] is the `Authorization` header of each request, and
  /// [refreshToken] the new one after a `401` — the request is then sent
  /// again with it, in the same run. [client] is what the requests go
  /// through, underneath [network]; without one, a client of its own.
  /// [userId] is whose `/ws` frames wake this sync; with
  /// [liveUpdates] false the feed stays off whatever the settings say, and
  /// [connectLiveFeed] opens its socket (a fake, in tests). [settings] keeps
  /// the panel's switches; `null` in tests that do not care. [extraTables]
  /// are synced beside the todos and the notes, each settling a conflict as
  /// [extraConflictConfigs] says — the conflict-strategy cases' kinds.
  new({
    required this._db,
    required this._backendUrl,
    required this._token,
    this._refreshToken,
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
      // What changed while the feed was down is not sent again: a
      // reconnect pulls every kind, each on its own.
      kinds: kinds,
      onChanged: (kind) => _pullBecauseServerSaidSo({kind}),
      log: _log,
      // The feed is signed in with the token every request carries.
      token: () async {
        final authorization = await _token();
        return authorization.startsWith('Bearer ')
            ? authorization.substring('Bearer '.length)
            : null;
      },
      connect: _openFeed,
    );
    // Switching the connection off drops the socket that is open, as losing
    // the network does.
    _stopFollowingNetwork = this.network.state.subscribe((online) {
      if (!online) live.dropConnection();
    });
    // A run that waits for the user is not syncing: what the state says
    // follows the conflicts asked and answered.
    _stopFollowingConflicts = conflicts.state.subscribe(
      (_) => _settleAndEmit(),
    );
  }

  /// The kinds this service syncs: the todos, the notes, and the kinds of
  /// the tables it was given beside them ([extraTables] — the conflict-
  /// strategy cases' in the app; none in a test that does not care). A run
  /// is accounted for by these kinds, so they are the engine's tables and
  /// nothing more.
  late final Set<String> kinds = {
    todoTable.kind,
    noteTable.kind,
    for (final table in _extraTables) table.kind,
  };

  /// What the runs the buttons start are called — in the state's
  /// [SyncServiceState.running], in the last run's summary, in the log.
  static const syncRun = 'Sync';
  static const sendNowRun = 'Send now';
  static const getChangesRun = 'Get changes';
  static const fullResyncRun = 'Full resync';

  /// The runs nobody pressed a button for.
  static const liveUpdateRun = 'Live update';
  static const autoSyncRun = 'Automatic sync';

  /// The push that asks again, after a restart, about the conflicts left
  /// without an answer.
  static const unansweredRun = 'Unanswered conflicts';

  /// The pull a session starts with while live updates are off.
  static const startRun = 'Pull at start';

  /// How long [close] waits for a run that is under way.
  static const _closeTimeout = Duration(seconds: 30);

  /// How many rows a pull asks for at a time: small enough that the Sync
  /// lab's "many rows" show the pages, a request each.
  static const pageSize = 50;

  final AppDatabase _db;
  final Uri _backendUrl;
  final AuthTokenProvider _token;
  final AuthTokenProvider? _refreshToken;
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
  late final SyncEngine<AppDatabase> _engine;
  StreamSubscription<SyncEvent>? _engineEvents;
  StreamSubscription<int>? _pendingCounts;
  StreamSubscription<int>? _stuckCounts;
  late final void Function() _stopFollowingNetwork;
  late final void Function() _stopFollowingConflicts;

  /// The engine's events, forwarded, and closed with the service.
  final _events = StreamController<SyncEvent>.broadcast();

  /// The runs under way, by the `runId` the engine gave them.
  final Map<int, _Run> _runs = {};

  /// The highest `runId` heard of.
  int _lastRunId = -1;

  /// The calls of this service's own that are in flight.
  final List<_Call> _calls = [];

  /// How the last run that ended went: [SyncActivity.idle] or
  /// [SyncActivity.failed] — what the state says once nothing runs.
  SyncActivity _outcome = SyncActivity.idle;

  /// Completes when nothing is running any more; `null` while nothing is.
  Completer<void>? _idle;

  /// What waits for runs to be over ([_until]).
  final List<({bool Function() over, Completer<void> done})> _waiters = [];

  /// The automatic sync's timer, while it is on.
  Timer? _autoTimer;

  /// How far this device's clock is off, as the engine reads it — the Sync
  /// lab's experiment ([setClockSkew]).
  Duration _clockSkew = Duration.zero;

  bool _started = false;
  bool _closed = false;

  /// What the engine does: runs starting and ending, their errors, every
  /// operation pushed or failed, conflicts.
  Stream<SyncEvent> get events => _events.stream;

  /// The retry budget after which an operation is stuck.
  int get maxOutboxTryCount => const SyncConfig().maxOutboxTryCount;

  /// How long the engine waits after a write before pushing it, with "send
  /// right after every change" on. Edits of one item made meanwhile are one
  /// operation in the outbox, and one request (the writer folds them).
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
    _engine.setPushOnEnqueue(pushOnChange);
    _emitState(value.copyWith(pushOnChange: pushOnChange));
    await live.setEnabled(enabled: _liveUpdatesAllowed && liveUpdates);
    _emitState(
      value.copyWith(
        autoSync: autoSync,
        autoSyncStartedAt: Value(_restartAutoSync(autoSync)),
      ),
    );
    // With live updates on, the feed's catch-up after it connects is the
    // pull a session starts with. Off, nothing would pull until a button,
    // the automatic sync or a write: a device the user comes back to would
    // show what it had.
    if (!liveUpdates) unawaited(_pullAtStart());
    unawaited(_askAgainAboutUnanswered());
  }

  Future<void> _pullAtStart() async {
    try {
      await _run(startRun, pushKinds: const {}, announce: false);
    } on Object {
      // Said in the log and the pill; the data on this device is there.
    }
  }

  /// The conflicts a session before this one left without an answer — the
  /// page was refreshed or closed over the dialog, the user signed out —
  /// are asked again, against what the server has now. The outbox kept
  /// them (`SyncEngine.getUnresolvedConflicts`); their items say "Conflict"
  /// meanwhile.
  Future<void> _askAgainAboutUnanswered() async {
    final List<Conflict> unanswered;
    try {
      unanswered = await _engine.getUnresolvedConflicts();
    } on Object {
      return;
    }
    if (unanswered.isEmpty || _closed) return;
    _log.add(
      '${counted(unanswered.length, 'conflict')} left without an answer '
      'before: asking again',
      level: SyncLogLevel.warning,
    );
    try {
      await _call(
        unansweredRun,
        kinds: {for (final conflict in unanswered) conflict.kind},
        trigger: SyncTrigger.manual,
        announce: false,
        work: _engine.resumeConflicts,
      );
    } on Object {
      // Said in the log; the items still say "Conflict".
    }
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
  ///
  /// At once, whatever is running: the engine switches its push after a
  /// write on or off while it runs (`SyncEngine.setPushOnEnqueue`) — off,
  /// the pushes waiting for their debounce, and its retries, are dropped; a
  /// push already under way finishes.
  Future<void> setPushOnChange({required bool enabled}) async {
    if (value.pushOnChange == enabled || _closed) return;
    _engine.setPushOnEnqueue(enabled);
    _emitState(value.copyWith(pushOnChange: enabled));
    await _settings?.setPushOnChange(value: enabled);
    _log.add(
      enabled
          ? 'Every change is now sent about '
                '${pushDebounce.inMilliseconds} ms after you make it'
          : 'Changes now wait for a sync',
    );
  }

  /// Puts the engine's clock [skew] off the device's — the Sync lab's "this
  /// device's clock is off". The engine reads the time through its
  /// `SyncConfig.clock`: whether a full resync is due, when a run started
  /// and ended, when an operation was tried and is tried again. Versions
  /// are the server's either way. For this session only.
  void setClockSkew(Duration skew) {
    if (_clockSkew == skew) return;
    _clockSkew = skew;
    _log.add(
      skew == Duration.zero
          ? "The engine's clock is the device's again"
          : "The engine's clock is ${_describeSkew(skew)}",
      level: SyncLogLevel.warning,
    );
  }

  /// How far the engine's clock is off the device's.
  Duration get clockSkew => _clockSkew;

  static String _describeSkew(Duration skew) {
    final ahead = !skew.isNegative;
    final size = skew.abs();
    final words = size.inDays >= 1
        ? counted(size.inDays, 'day')
        : size.inHours >= 1
        ? counted(size.inHours, 'hour')
        : counted(size.inMinutes, 'minute');
    return '$words ${ahead ? 'ahead' : 'behind'}';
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
  Future<SyncStats> fullResync({bool clearData = false}) => _call(
    fullResyncRun,
    kinds: kinds,
    trigger: SyncTrigger.manual,
    announce: true,
    // The run's result — its counts, the operations left stuck and the
    // first thing that went wrong on the way (a pulled row this device could
    // not store) — as `syncRun` has it for the other buttons.
    work: () => _engine.fullResyncRun(clearData: clearData),
  );

  /// The operations that ran out of retries.
  Future<List<Op>> stuckOperations() => _engine.getStuckOperations();

  /// The outbox entries of [kinds] and [ids], as they change — with when
  /// the engine tries each again by itself: what the chips follow.
  Stream<List<OutboxEntry>> watchOutboxEntries({
    Set<String>? kinds,
    Set<String>? ids,
  }) => _engine.watchOutboxEntries(kinds: kinds, ids: ids);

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
  }) => _call(
    what,
    kinds: {...pushKinds ?? kinds, ...pullKinds ?? kinds},
    trigger: trigger,
    announce: announce,
    work: () => _engine.syncRun(
      pushKinds: pushKinds,
      pullKinds: pullKinds,
      trigger: trigger,
    ),
  );

  /// Runs [work] — a run of the engine's, of [kinds] — as a call of [what],
  /// and says how it went.
  Future<SyncStats> _call(
    String what, {
    required Set<String> kinds,
    required SyncTrigger trigger,
    required bool announce,
    required Future<SyncRunResult> Function() work,
  }) async {
    final call = _begin(
      what,
      kinds: kinds,
      trigger: trigger,
      announce: announce,
    );
    try {
      final result = await work();
      _finishAndEmit(
        call,
        result.stats,
        result.firstError,
        result.stuckOpsCount,
        announce: announce,
      );
      return result.stats;
    } on Object catch (error) {
      _failAndEmit(call, error, announce: announce);
      rethrow;
    }
  }

  // ---------------------------------------------------------------------
  // What is running
  // ---------------------------------------------------------------------

  /// A call of [what], over [kinds], under way from now on: the runs under
  /// way now are ones it joins or waits for.
  _Call _begin(
    String what, {
    required Set<String> kinds,
    required SyncTrigger trigger,
    required bool announce,
  }) {
    final call = _Call(
      what: what,
      kinds: kinds,
      trigger: trigger,
      underWay: {..._runs.keys},
      lastRunId: _lastRunId,
    );
    _calls.add(call);
    _settleIdle();
    _emitState(
      value.copyWith(
        activity: _activity,
        progress: 0,
        message: announce ? const Value(null) : const Value.absent(),
        running: [...value.running, what],
      ),
    );
    return call;
  }

  /// [call] is over, and with it every run it was made over: the runs of
  /// its kinds that were under way when it was made — it joined them, or
  /// waited for them — and its own, which carry its trigger. One of them
  /// that failed said so without its `runId`.
  void _end(_Call call) {
    _calls.remove(call);
    _runs.removeWhere(
      (id, run) =>
          run.kinds.any(call.kinds.contains) &&
          (call.underWay.contains(id) ||
              (id > call.lastRunId && run.trigger == call.trigger)),
    );
    _settleIdle();
  }

  /// [SyncServiceState.running] without one run of [what].
  List<String> _without(String what) {
    final running = [...value.running];
    running.remove(what);
    return running;
  }

  void _finishAndEmit(
    _Call call,
    SyncStats stats,
    SyncErrorInfo? firstError,
    int stuckOps, {
    required bool announce,
  }) {
    final summary = LastSyncSummary(
      what: call.what,
      at: _now(),
      stats: stats,
      stuckOps: stuckOps,
      firstError: firstError == null ? null : describeFailure(firstError),
    );
    _end(call);
    _outcome = SyncActivity.idle;
    _log.add(summary.headline);
    _emitState(
      value.copyWith(
        activity: _activity,
        progress: 1,
        lastSync: Value(summary),
        autoSyncStartedAt: value.autoSync.enabled
            ? Value(value.autoSyncStartedAt ?? _now())
            : const Value.absent(),
        message: announce
            ? Value(SyncRanMessage(summary))
            : const Value.absent(),
        running: _without(call.what),
      ),
    );
  }

  void _failAndEmit(_Call call, Object error, {required bool announce}) {
    _end(call);
    _outcome = SyncActivity.failed;
    _log.add(
      '${call.what} failed: '
      '${describeFailure(SyncErrorInfo.fromError(error)).words}',
      level: SyncLogLevel.error,
    );
    _emitState(
      value.copyWith(
        activity: _activity,
        message: announce
            ? Value(SyncFailedMessage(error, what: call.what))
            : const Value.absent(),
        running: _without(call.what),
      ),
    );
  }

  /// Whether anything is under way: a call of this service's own, or a run
  /// the engine announced and has not ended — waiting for the user
  /// included. [close] waits for it.
  bool get _busy => _calls.isNotEmpty || _runs.isNotEmpty;

  /// Whether something is under way that does not only wait for the user:
  /// what "syncing" means to the pill and the buttons.
  bool get _working {
    final waiting = conflicts.waitingKinds;
    return _runs.values.any((run) => !_waitsForTheUser(run, waiting)) ||
        _calls.any((call) => !_callWaitsForTheUser(call, waiting));
  }

  /// A run that pushes a kind whose conflict is being asked stands still in
  /// the resolver until the user answers.
  static bool _waitsForTheUser(_Run run, Set<String> waiting) =>
      run.push && run.kinds.any(waiting.contains);

  /// A call whose kinds are either done or wait for the user: every request
  /// of a kind whose run waits joins it, or waits after it.
  static bool _callWaitsForTheUser(_Call call, Set<String> waiting) =>
      waiting.isNotEmpty &&
      call.kinds.any(waiting.contains) &&
      call.kinds.every(
        (kind) => waiting.contains(kind) || call.done.contains(kind),
      );

  /// What the state says: syncing while anything but a question to the user
  /// is under way, waiting while only that is, otherwise how the last run
  /// went.
  SyncActivity get _activity => _working
      ? SyncActivity.syncing
      : _busy
      ? SyncActivity.waiting
      : _outcome;

  /// Keeps [_idle] in step with what is running, and lets go of what waits
  /// for something to be over ([_until]); emits nothing.
  void _settleIdle() {
    if (_busy) {
      _idle ??= Completer<void>();
    } else {
      _idle?.complete();
      _idle = null;
    }
    for (final waiter in [..._waiters]) {
      if (_closed || waiter.over()) {
        _waiters.remove(waiter);
        waiter.done.complete();
      }
    }
  }

  /// Completes once [over] holds — checked whenever a run or a call starts
  /// or ends — or the service closes.
  Future<void> _until(bool Function() over) {
    if (_closed || over()) return Future.value();
    final waiter = (over: over, done: Completer<void>());
    _waiters.add(waiter);
    return waiter.done.future;
  }

  void _emitState(SyncServiceState state) {
    if (!isClosed) emit(state);
  }

  /// A run the engine announced: under way until its [SyncCompleted].
  ///
  /// A kind runs one run at a time, and a full resync waits for them: a run
  /// still open for one of these kinds has ended by now — it failed, and a
  /// failure does not carry the `runId`.
  void _runStarted(SyncRunStarted run) {
    _runs.removeWhere((_, open) => open.kinds.any(run.kinds.contains));
    _runs[run.runId] = (
      kinds: run.kinds,
      push: run.push,
      pull: run.pull,
      trigger: run.trigger,
    );
    if (run.runId > _lastRunId) _lastRunId = run.runId;
    _settleAndEmit();
  }

  void _runCompleted(SyncCompleted run) {
    final id = run.runId;
    if (id == null) return;
    // The calls this run was for — it was under way when they were made, or
    // started since — have that much done.
    for (final call in _calls) {
      if (call.underWay.contains(id) || id > call.lastRunId) {
        call.done.addAll(run.kinds ?? const {});
      }
    }
    if (_runs.remove(id) == null) return;
    _outcome = SyncActivity.idle;
    _settleAndEmit();
  }

  /// A failure while a run the engine started by itself — the push after a
  /// write, or its retry — is the only one of its phase under way, and
  /// nothing of this service's own is: that run has ended. A row the pull
  /// or a discard could not store ([ParseException]) is reported on the way,
  /// and ends nothing.
  void _runFailed(SyncErrorEvent event) {
    if (_calls.isNotEmpty || event.error is ParseException) return;
    final failing = [
      for (final MapEntry(key: id, value: run) in _runs.entries)
        if (_startedByTheEngine(run.trigger) &&
            (event.phase == SyncPhase.push ? run.push : run.pull))
          id,
    ];
    if (failing.length != 1) return;
    _runs.remove(failing.single);
    _outcome = SyncActivity.failed;
    _settleAndEmit();
  }

  static bool _startedByTheEngine(SyncTrigger trigger) =>
      trigger == SyncTrigger.enqueue || trigger == SyncTrigger.retry;

  void _settleAndEmit() {
    _settleIdle();
    _emitState(value.copyWith(activity: _activity));
  }

  // ---------------------------------------------------------------------
  // The engine
  // ---------------------------------------------------------------------

  SyncEngine<AppDatabase> _buildEngine() {
    final engine = createRestSyncEngine<AppDatabase>(
      db: _db,
      base: _backendUrl,
      token: _token,
      // A request answered `401` — a token the server forgot, signed out,
      // expired — is sent again in the same run with a new one.
      refreshToken: _refreshToken,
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
        pageSize: pageSize,
        // The device's clock, as far off as the Sync lab puts it.
        clock: () => DateTime.now().add(_clockSkew),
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

  /// Starts the automatic sync as [settings] say, and returns when its
  /// timer started — `null` when it is off. Emits nothing.
  ///
  /// The timer is the service's, not the engine's `startAuto`: its runs are
  /// calls of the service's own, whose future says when one ended — also
  /// when it failed, which the events do not say of a run by its `runId`.
  /// They carry `SyncTrigger.auto` all the same.
  DateTime? _restartAutoSync(AutoSyncSettings settings) {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!settings.enabled || _closed) return null;
    _autoTimer = Timer.periodic(settings.interval, (_) => _syncAutomatically());
    return _now();
  }

  void _syncAutomatically() {
    if (_closed) return;
    unawaited(
      _run(
        autoSyncRun,
        announce: false,
        trigger: SyncTrigger.auto,
      ).then<void>((_) {}, onError: (Object _) {}),
    );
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
  /// A pull of those kinds that is under way may have read before the
  /// change, and the engine would join this one to it: this one waits for
  /// it and pulls afterwards. Nothing else is waited for — a run of another
  /// kind, a push (the engine runs this pull after a push of its kind that
  /// is under way by itself).
  Future<void> _pullBecauseServerSaidSo(Set<String> woken) async {
    final pull = woken.intersection(kinds);
    if (pull.isEmpty || _closed) return;
    await _until(
      () =>
          !_runs.values.any((run) => run.pull && run.kinds.any(pull.contains)),
    );
    if (_closed) return;
    // Named as the run a wake starts: the sync log calls it a live update.
    await _run(
      liveUpdateRun,
      pushKinds: const {},
      pullKinds: pull,
      announce: false,
      trigger: SyncTrigger.wake,
    );
  }

  void _handleEvent(SyncEvent event) {
    if (!_events.isClosed) _events.add(event);
    switch (event) {
      case SyncRunStarted():
        _runStarted(event);
        log(LogTopic.sync, '$event', level: LogLevel.verbose);
      case FullResyncStarted(:final reason):
        _log.add(switch (reason) {
          FullResyncReason.scheduled =>
            'Full resync: everything is read again — this device has not '
                'read everything for a while, or never has',
          FullResyncReason.manual =>
            'Full resync: everything is read again, as asked',
        });
      case SyncStarted(:final phase):
        _log.add('Sync ${phase.name} started…', verbose: true);
      case SyncProgress(:final done, :final total):
        if (total > 0) _emitState(value.copyWith(progress: done / total));
      case SyncCompleted():
        _runCompleted(event);
      case SyncErrorEvent(:final phase, :final error):
        _runFailed(event);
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
      case PullPageProcessedEvent(
        :final kind,
        :final pageSize,
        :final totalDone,
      ):
        _log.add('Pulled a page of $pageSize $kind ($totalDone so far)');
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
    _autoTimer?.cancel();
    _autoTimer = null;
    _stopFollowingNetwork();
    _stopFollowingConflicts();
    await live.close();
    _settleIdle();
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

/// A run the engine announced, while it is under way: its kinds, its
/// phases, and what started it.
typedef _Run = ({Set<String> kinds, bool push, bool pull, SyncTrigger trigger});

/// A call of the service's own — a button, a live update, the automatic
/// sync — while its future has not completed.
final class _Call {
  new({
    required this.what,
    required this.kinds,
    required this.trigger,
    required this.underWay,
    required this.lastRunId,
  });

  /// What it is called: `Sync`, `Live update`, …
  final String what;

  /// The kinds it pushes or pulls.
  final Set<String> kinds;

  /// What its runs say started them.
  final SyncTrigger trigger;

  /// The runs under way when it was made: it joined them, or waits for
  /// them.
  final Set<int> underWay;

  /// The highest `runId` heard of when it was made: a run of its trigger
  /// after that one may be its own.
  final int lastRunId;

  /// The kinds whose run for it has ended.
  final Set<String> done = {};
}
