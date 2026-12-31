import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart' show counted;
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/socket_io_updates.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:docs_example/features/sync/data/switchable_client.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/failures/sync_message.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:docs_example/features/sync/model/lead_news.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart'
    show AppLifecycleSyncHandler, NetworkSyncHandler;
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
    this.follower = false,
    this.lead,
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

  /// Whether another tab of this device runs the sync of this user: this
  /// one sends nothing itself and asks no conflict — it asks that tab
  /// (`SyncLeadership`; QA 2026-09-28 SD-1).
  final bool follower;

  /// What the lead tab told this one, while it follows: how its last run
  /// went and where its live feed stands — what this tab's panel shows,
  /// "in the other tab" (QA round 3's N20, N21).
  final LeadNews? lead;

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
    bool? follower,
    Value<LeadNews?> lead = const Value.absent(),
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
    follower: follower ?? this.follower,
    lead: lead.present ? lead.value : this.lead,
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
          listEquals(other.running, running) &&
          other.follower == follower &&
          other.lead == lead;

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
    follower,
    lead,
  );

  @override
  String toString() =>
      'SyncServiceState(${activity.name}, $pending pending, $stuck stuck)';
}

/// A call of the service's own — a button, the pull at start, a live
/// update, the catch-up after live updates connected — as it starts and as
/// it ends ([ended]): what the sync log names the runs it makes by
/// ([SyncService.calls]). The engine's trigger alone cannot tell them
/// apart: the pull at start and "Get changes" are both `manual`, a live
/// update and the catch-up after connecting both `wake`.
@immutable
final class SyncCallNote {
  const new({
    required this.id,
    required this.what,
    required this.trigger,
    required this.kinds,
    this.ended = false,
  });

  /// Which call: the same for its start and its end.
  final int id;

  /// What it is called — [SyncService.startRun], [SyncService.getChangesRun]…
  final String what;

  /// The trigger its engine runs carry.
  final SyncTrigger trigger;

  /// The kinds it syncs.
  final Set<String> kinds;

  /// Whether this says it ended.
  final bool ended;

  @override
  String toString() =>
      'SyncCallNote(#$id $what, ${trigger.name}${ended ? ', ended' : ''})';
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
/// ### Catching up
///
/// The wake listener's two handlers say when the app missed something —
/// back on screen (`AppLifecycleSyncHandler`), the network back after a
/// loss (`NetworkSyncHandler`) — and the sync they set off is a call of
/// this service's own, named for its cause ([backOnScreenRun],
/// [networkBackRun]): the handlers' defaults would sync the engine behind
/// its back, a run the sync log could not name. Off screen, the service's
/// own automatic sync waits; the catch-up starts it again.
///
/// ### The readings, over socket.io
///
/// The backend says every change on two feeds: `/ws` ([live]) and the same
/// in socket.io's shape, `/socket_io/` ([socketIo], case L6). `/ws` wakes
/// the session's engine; the kinds of [socketIoKinds] — the readings, which
/// the Tables page sends in batches — have an engine of their own here,
/// which only pulls, when the socket.io feed says so: calls of this
/// service's own ([socketIoUpdateRun], [socketIoCatchUpRun]), whose runs
/// the sync log tells under ids below zero ([wakeRunId]). Such a pull waits
/// for this device's full sync, whose markers are the database's
/// ([_pullOverSocketIo]). The panel's live updates switch, the airplane
/// switch and the lead tab hold for both feeds.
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
/// A run that fails ends with a [SyncErrorEvent], which names its `runId`
/// since core 0.3.0 (before, it did not). The service's own calls know
/// their end from their future all the same, and with it the runs they
/// were made over; that is why the automatic sync is a timer of the
/// service's own ([setAutoSync]) and not the engine's `startAuto`.
/// What is left — the engine's pushes after a write, which fail only when
/// something is very wrong, since a failed operation is counted, not
/// thrown — ends with its `SyncCompleted`, with the next run of its kind
/// (the engine runs a kind one run at a time), or with a failure while it
/// is the only one of its kind under way.
final class SyncService extends CubitSignal<SyncServiceState> {
  /// [token] is the `Authorization` header of each request, and
  /// [refreshToken] the new one after a `401` — the request is then sent
  /// again with it, in the same run. [renewToken] signs in again when the
  /// live feed was refused. [client] is what the requests go
  /// through, underneath [network]; without one, a client of its own.
  /// [userId] is whose `/ws` frames wake this sync, and the user the engine
  /// syncs the database for (`SyncEngine.owner`: an engine for anybody else
  /// is refused, `DatabaseOwnerException`); with
  /// [liveUpdates] false the feed stays off whatever the settings say, and
  /// [connectLiveFeed] opens its socket (a fake, in tests). [settings] keeps
  /// the panel's switches; `null` in tests that do not care. [leadership]
  /// says whether this tab runs the sync or another tab of the device does
  /// (the only one, off the web and in tests). [extraTables]
  /// are synced beside the todos and the notes, each settling a conflict as
  /// [extraConflictConfigs] says — the conflict-strategy cases' kinds.
  ///
  /// With [followLifecycle] the service follows the app's lifecycle
  /// (`AppLifecycleSyncHandler`): hidden, its automatic sync waits; back on
  /// screen, one sync catches up ([backOnScreenRun]). With [connectivity],
  /// the device's network (`NetworkSyncHandler`): back after a loss, one
  /// sync catches up ([networkBackRun]). A session of the app follows both
  /// (`SessionEnvironment`); a test that does not care, neither.
  new({
    required this._db,
    required this._backendUrl,
    required this._token,
    this._refreshToken,
    Future<bool> Function(String? rejected)? renewToken,
    required this.todoTable,
    required this.noteTable,
    required this.conflicts,
    required this._log,
    http.Client? client,
    NetworkSwitch? network,
    this._settings,
    String? userId,
    String? device,
    bool liveUpdates = true,
    this._connectLiveFeed,
    this._maxRetries = maxRetries,
    this._requestTimeout = const Duration(seconds: 10),
    DateTime Function()? clock,
    this._extraTables = const [],
    this._extraConflictConfigs = const {},
    SyncLeadership? leadership,
    this._followLifecycle = false,
    this._connectivity,
    this._socketIoTables = const [],
  }) : _leadership = leadership ?? SoleSyncLeadership(),
       network = network ?? NetworkSwitch(),
       _ownsNetwork = network == null,
       _liveUpdatesAllowed = liveUpdates,
       _now = clock ?? DateTime.now,
       super(
         initialState: const SyncServiceState(),
         options: const SignalOptions(name: 'SyncService'),
       ) {
    _client = SwitchableClient(this.network, inner: client);
    _engine = _buildEngine(owner: userId);
    // Both feeds are signed in with the token every request carries.
    Future<String?> feedToken() async {
      final authorization = await _token();
      return authorization.startsWith('Bearer ')
          ? authorization.substring('Bearer '.length)
          : null;
    }

    live = LiveUpdates(
      backendUrl: _backendUrl,
      userId: userId,
      device: device,
      // What changed while the feed was down is not sent again: a
      // reconnect pulls every kind, each on its own.
      kinds: kinds,
      onChanged: (kind) => _pullBecauseServerSaidSo({kind}),
      // After connecting: the same pull, named for what it is — nothing
      // may have changed (QA 2026-09-28 F8).
      // One call of every kind: one run in the log (QA round 3's N4).
      onCatchUp: (kinds) => _pullBecauseServerSaidSo(kinds, what: catchUpRun),
      log: _log,
      token: feedToken,
      // Refused (an expired sign-in): signed in again, and back at once.
      renewToken: renewToken,
      connect: _openFeed,
    );
    // The kinds woken over socket.io: an engine of their own pulls them —
    // the session's does not sync them — when the feed's second shape says
    // so, under calls named for it.
    final wakeEngine = _wakeEngine = _buildWakeEngine(owner: userId);
    socketIo = wakeEngine == null
        ? null
        : SocketIoUpdates(
            backendUrl: _backendUrl,
            kinds: socketIoKinds,
            device: device,
            onChanged: (kinds) => _pullOverSocketIo(kinds, socketIoUpdateRun),
            onCatchUp: (kinds) => _pullOverSocketIo(kinds, socketIoCatchUpRun),
            log: _log,
            network: this.network,
            token: feedToken,
            renewToken: renewToken,
          );
    // Back on screen: a sync of this service's own, named for its cause —
    // the handler's default would sync the engine behind the service's
    // back, a run the log could not name. No interval: the automatic sync
    // is this service's timer, which it pauses itself.
    _lifecycle = _followLifecycle
        ? AppLifecycleSyncHandler<AppDatabase>(
            engine: _engine,
            onPause: _wentOffScreen,
            onResume: _cameBackOnScreen,
          )
        : null;
    // The network back after a loss: the same, named for its own cause.
    _networkHandler = switch (_connectivity) {
      final connectivity? => NetworkSyncHandler<AppDatabase>(
        engine: _engine,
        connectivity: connectivity,
        onReconnect: () => _catchUp(networkBackRun),
        // What is left once a catch-up's failure is in the log: the
        // platform that could not say whether there is a network.
        onError: (error, _, [context]) => log(
          LogTopic.sync,
          '${context ?? 'NetworkSyncHandler'}: $error',
          level: LogLevel.warning,
        ),
      ),
      null => null,
    };
    // Switching the connection off drops the sockets that are open, as
    // losing the network does.
    _stopFollowingNetwork = this.network.state.subscribe((online) {
      if (online) return;
      live.dropConnection();
      socketIo?.dropConnection();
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

  /// The pull of every kind after the live feed (re)connected: what may
  /// have changed while it was not listening.
  static const catchUpRun = 'Live updates connected';

  /// A send another tab of this device asked this one — the lead tab — for:
  /// a change made there, with "Send right after every change" on.
  static const forwardedRun = 'Sent for another tab';

  /// The sync after the app came back on screen: what changed while it was
  /// away (`AppLifecycleSyncHandler`).
  static const backOnScreenRun = 'Back on screen';

  /// The sync after the network came back from a loss
  /// (`NetworkSyncHandler`).
  static const networkBackRun = 'The network is back';

  /// The pull of [socketIoKinds] the backend's socket.io feed asked for: a
  /// live update over the feed's second shape ([socketIo]).
  static const socketIoUpdateRun = 'Live update (socket.io)';

  /// The pull of every one of [socketIoKinds] after the socket.io feed
  /// (re)connected.
  static const socketIoCatchUpRun = 'Live updates connected (socket.io)';

  /// How long [close] waits for a run that is under way.
  static const _closeTimeout = Duration(seconds: 30);

  /// How many rows a pull asks for at a time — the demo's, not the engine's
  /// default of 500: small enough that the Sync lab's 120 rows and the
  /// cases' 1,200 tags show the pages, a request each.
  static const pageSize = 50;

  /// How often the transport tries a request again after a `5xx`, a `429`
  /// or no answer, before the run fails: once — an interactive app answers
  /// "Send now" quickly (see the engine below).
  static const maxRetries = 1;

  /// How many times the transport sends one request at most: what a
  /// simulated failure has to outlast to fail a run rather than be retried
  /// away (case P2's cut).
  static const requestAttempts = maxRetries + 1;

  final AppDatabase _db;
  final Uri _backendUrl;
  final AuthTokenProvider _token;
  final AuthTokenProvider? _refreshToken;
  final SyncLog _log;
  final SyncSettings? _settings;
  final WebSocketChannel Function(Uri url)? _connectLiveFeed;
  final int _maxRetries;
  final Duration _requestTimeout;
  final DateTime Function() _now;
  final bool _liveUpdatesAllowed;
  final bool _ownsNetwork;
  final List<SyncableTable<dynamic>> _extraTables;
  final Map<String, TableConflictConfig> _extraConflictConfigs;
  final bool _followLifecycle;
  final Connectivity? _connectivity;
  final List<SyncableTable<dynamic>> _socketIoTables;

  /// The kinds woken over socket.io and pulled by an engine of their own —
  /// the readings, in the app; none in a test that does not care. Not
  /// [kinds]: the session's engine does not sync them.
  late final Set<String> socketIoKinds = {
    for (final table in _socketIoTables) table.kind,
  };

  /// The backend's live feed in socket.io's shape, for [socketIoKinds];
  /// `null` without them. On and off by the setting [live] follows — the
  /// panel's Live updates switch — not with [live] itself: a case that turns
  /// `/ws` off for a moment leaves this one on.
  late final SocketIoUpdates? socketIo;

  /// The engine of [socketIoKinds] — it only pulls, when [socketIo] says
  /// so — and its events, which the sync log hears as this service's.
  late final SyncEngine<AppDatabase>? _wakeEngine;
  StreamSubscription<SyncEvent>? _wakeEvents;

  /// The call of [socketIoKinds] that waits for this device's full sync
  /// ([_pullOverSocketIo]): run when a call of this service's ends well.
  String? _owedOverSocketIo;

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

  /// This service's calls as they start and end — synchronous, so a
  /// listener hears of a call before the engine announces its runs.
  final _callNotes = StreamController<SyncCallNote>.broadcast(sync: true);
  var _callIds = 0;

  /// The runs under way, by the `runId` the engine gave them.
  final Map<int, _Run> _runs = {};

  /// The highest `runId` heard of.
  int _lastRunId = -1;

  /// The calls of this service's own that are in flight.
  final List<_Call> _calls = [];

  /// The resolutions written onto the server since the call of their kind
  /// last ended, by kind — what [LastSyncSummary.forced] counts: a kind's
  /// pushes run one at a time, so what a kind's call finds here is its own.
  final Map<String, int> _forcedSent = {};

  /// This device's own changes that pulls brought back since the call of
  /// their kind last ended, by kind — what [LastSyncSummary.echoes] counts
  /// ([noteEchoes]).
  final Map<String, int> _echoes = {};

  /// Another device's rows that pulls read again as they were here, since
  /// the call of their kind last ended, by kind — what
  /// [LastSyncSummary.readAgain] counts ([noteReadAgain]).
  final Map<String, int> _readAgain = {};

  /// How the last run that ended went: [SyncActivity.idle] or
  /// [SyncActivity.failed] — what the state says once nothing runs.
  SyncActivity _outcome = SyncActivity.idle;

  /// Completes when nothing is running any more; `null` while nothing is.
  Completer<void>? _idle;

  /// What waits for runs to be over ([_until]).
  final List<({bool Function() over, Completer<void> done})> _waiters = [];

  /// The automatic sync's timer, while it is on.
  Timer? _autoTimer;

  /// The app's lifecycle, while this service follows it: started with the
  /// service, disposed with it.
  late final AppLifecycleSyncHandler<AppDatabase>? _lifecycle;

  /// The device's network, while this service follows it: started with the
  /// service, disposed with it.
  late final NetworkSyncHandler<AppDatabase>? _networkHandler;

  /// Whether the app is off screen, as far as this service follows it: the
  /// automatic sync waits meanwhile.
  bool _offScreen = false;

  /// How many times the app went off screen: a catch-up that ends after the
  /// app went away again starts no timer.
  int _timesAway = 0;

  /// How far this device's clock is off, as the engine reads it — the Sync
  /// lab's experiment ([setClockSkew]).
  Duration _clockSkew = Duration.zero;

  bool _started = false;
  bool _closed = false;

  /// Whether this tab runs the sync, and the channel to the one that does.
  final SyncLeadership _leadership;
  StreamSubscription<String>? _askedSubscription;
  StreamSubscription<String>? _toldSubscription;

  /// Stops telling the tabs that follow of the live feed's changes.
  void Function()? _stopTellingLive;

  /// A tab that follows: the outbox's count last seen, and the ask for a
  /// send that waits for its debounce.
  int _followedCount = 0;
  Timer? _askToSend;

  /// What the engine does: runs starting and ending, their errors, every
  /// operation pushed or failed, conflicts.
  Stream<SyncEvent> get events => _events.stream;

  /// This service's calls, as they start and end: what the sync log names
  /// the runs by — "Pull at start" rather than "Get changes" (QA 2026-09-28
  /// F8).
  Stream<SyncCallNote> get calls => _callNotes.stream;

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
    // The app's lifecycle, followed from now on — before the automatic sync
    // starts: an app that starts off screen (a tab opened in the
    // background) waits to be shown.
    if (_lifecycle case final lifecycle?) {
      _offScreen = !_onScreen(WidgetsBinding.instance.lifecycleState);
      lifecycle.start();
    }
    // And the network: whether the device starts without one is asked now.
    if (_networkHandler case final network?) {
      await network.start();
      if (_closed) return;
    }
    // What this engine sends: its kinds' operations. Another engine's (the
    // readings', which "Send the readings" sends) wait in the same outbox,
    // and a Send now here could never send them (QA round 4, N32).
    _pendingCounts = _db.outbox.watchPendingCount(kinds: kinds).listen((count) {
      _emitState(value.copyWith(pending: count));
      _followerQueued(count);
    });
    _stuckCounts = _db.outbox
        .watchStuckCount(minTryCount: maxOutboxTryCount, kinds: kinds)
        .listen((count) => _emitState(value.copyWith(stuck: count)));

    _askedSubscription = _leadership.asked.listen(_onAsked);
    _toldSubscription = _leadership.told.listen(_onTold);
    if (_leadership.leads.value) {
      await _lead();
      return;
    }
    // Another tab of this device runs the sync: this one follows — it sends
    // nothing itself and asks no conflict — until it leads.
    _engine.setPushOnEnqueue(false);
    final settings = await _readSettings();
    if (_closed) return;
    _emitState(
      value.copyWith(
        follower: true,
        pushOnChange: settings.pushOnChange,
        autoSync: settings.autoSync,
      ),
    );
    _log.add(
      'Another tab of this device runs the sync: this one asks it to send',
    );
    _leadership.leads.addListener(_leadsChanged);
    // How the lead tab's sync stands, for this tab's panel: it tells.
    _leadership.ask(_askNews);
  }

  /// This device's settings for this user: automatic sync, "send right
  /// after every change", live updates.
  Future<({AutoSyncSettings autoSync, bool pushOnChange, bool liveUpdates})>
  _readSettings() async {
    final settings = _settings;
    return (
      autoSync: await settings?.autoSync() ?? AutoSyncSettings.off,
      pushOnChange: await settings?.pushOnChange() ?? false,
      liveUpdates: await settings?.liveUpdates() ?? true,
    );
  }

  /// This tab runs the sync — from the start, or once the tab that did went:
  /// what the settings ask for, the pull a session starts with, and the
  /// conflicts left without an answer.
  Future<void> _lead() async {
    final settings = await _readSettings();
    if (_closed) return;
    _engine.setPushOnEnqueue(settings.pushOnChange);
    _emitState(
      value.copyWith(follower: false, pushOnChange: settings.pushOnChange),
    );
    await live.setEnabled(enabled: _liveUpdatesAllowed && settings.liveUpdates);
    await socketIo?.setEnabled(enabled: settings.liveUpdates);
    _emitState(
      value.copyWith(
        autoSync: settings.autoSync,
        autoSyncStartedAt: Value(_restartAutoSync(settings.autoSync)),
      ),
    );
    // With live updates on, the feed's catch-up after it connects is the
    // pull a session starts with. Off, nothing would pull until a button,
    // the automatic sync or a write: a device the user comes back to would
    // show what it had.
    if (!settings.liveUpdates) unawaited(_pullAtStart());
    unawaited(_askAgainAboutUnanswered());
    // The tabs that follow show how this one's sync stands: told now, and
    // whenever its live feed or its last run changes.
    _stopTellingLive?.call();
    _stopTellingLive = live.state.subscribe((_) => _tell());
  }

  /// Tells the tabs that follow how this tab's sync stands — its last run,
  /// its live feed — while it leads (QA round 3's N20, N21).
  void _tell() {
    if (_closed || !_started || !_leadership.leads.value) return;
    _leadership.tell(
      LeadNews(lastSync: value.lastSync, live: live.value).encode(),
    );
  }

  /// What the lead tab told, while this one follows.
  void _onTold(String text) {
    if (_closed || _leadership.leads.value) return;
    final news = LeadNews.decode(text);
    if (news != null) _emitState(value.copyWith(lead: Value(news)));
  }

  /// The tab that ran the sync went: this one leads now.
  void _leadsChanged() {
    if (!_leadership.leads.value || _closed) return;
    _leadership.leads.removeListener(_leadsChanged);
    _askToSend?.cancel();
    _log.add('This tab runs the sync now: the tab that ran it went');
    _emitState(value.copyWith(lead: const Value(null)));
    unawaited(_lead());
  }

  /// A tab that follows saw the outbox grow: with "send right after every
  /// change" on, it asks the lead tab to send, once the edits settled.
  void _followerQueued(int count) {
    final grew = count > _followedCount;
    _followedCount = count;
    if (!value.follower || !grew || !value.pushOnChange || _closed) return;
    _askToSend?.cancel();
    _askToSend = Timer(pushDebounce, () => _leadership.ask(_askPush));
  }

  /// What a tab that follows asks for when a change of its waits.
  static const _askPush = 'push';

  /// What a tab that follows asks for when its switches changed.
  static const _askSettings = 'settings';

  /// What a tab that follows asks for when it opens: the lead tab's news.
  static const _askNews = 'news';

  /// What another tab of this device asked this one — the lead — to run.
  void _onAsked(String what) {
    if (_closed || !_leadership.leads.value) return;
    Future<void> quietly(Future<Object?> work) =>
        work.then<void>((_) {}, onError: (Object _) {});
    switch (what) {
      case _askPush:
        unawaited(
          quietly(_run(forwardedRun, pullKinds: const {}, announce: false)),
        );
      case _askSettings:
        unawaited(_applySettingsOfAnotherTab());
      case _askNews:
        _tell();
      // The tab that asks came back on screen; this one may not see it.
      case backOnScreenRun:
        unawaited(_catchUp(what));
      case syncRun:
        unawaited(quietly(_run(what, announce: false)));
      case sendNowRun:
        unawaited(quietly(_run(what, pullKinds: const {}, announce: false)));
      case fullResyncRun:
        unawaited(
          quietly(
            _call(
              fullResyncRun,
              kinds: kinds,
              trigger: SyncTrigger.manual,
              announce: false,
              work: _engine.fullResyncRun,
            ),
          ),
        );
    }
  }

  /// Another tab of this device changed the switches: the lead tab follows
  /// what the device's settings say now.
  Future<void> _applySettingsOfAnotherTab() async {
    final settings = await _readSettings();
    if (_closed) return;
    _engine.setPushOnEnqueue(settings.pushOnChange);
    await live.setEnabled(enabled: _liveUpdatesAllowed && settings.liveUpdates);
    await socketIo?.setEnabled(enabled: settings.liveUpdates);
    _emitState(
      value.copyWith(
        pushOnChange: settings.pushOnChange,
        autoSync: settings.autoSync,
        autoSyncStartedAt: settings.autoSync == value.autoSync
            ? const Value.absent()
            : Value(_restartAutoSync(settings.autoSync)),
      ),
    );
  }

  /// A button that sends, pressed in a tab that follows: the lead tab is
  /// asked to run it, and this one says so.
  Future<SyncStats> _askTheLead(String what) async {
    _leadership.ask(what);
    _log.add('$what: asked the tab that runs the sync');
    _emitState(value.copyWith(message: Value(SyncAskedMessage(what))));
    return const SyncStats();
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
  // Catching up: back on screen, the network back
  // ---------------------------------------------------------------------

  /// Whether [state] is on screen, as the lifecycle handler reads it:
  /// `inactive` is — the window unfocused, a glance at the app switcher —
  /// and so is nothing reported yet.
  static bool _onScreen(AppLifecycleState? state) => switch (state) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  /// The app went off screen (`AppLifecycleSyncHandler.onPause`): the
  /// automatic sync waits for it — a timer in a hidden tab syncs for
  /// nobody, and the catch-up when the app is back does what it would have.
  void _wentOffScreen() {
    if (_closed) return;
    _offScreen = true;
    _timesAway++;
    if (_autoTimer == null) return;
    _autoTimer?.cancel();
    _autoTimer = null;
    _log.add(
      'The app is off screen: the automatic sync waits until it is back',
      verbose: true,
    );
    _emitState(value.copyWith(autoSyncStartedAt: const Value(null)));
  }

  /// The app is back on screen (`AppLifecycleSyncHandler.onResume`): one
  /// sync catches up on what changed while it was away, and the automatic
  /// sync starts again after it — unless the app went away again first.
  void _cameBackOnScreen() {
    if (_closed) return;
    _offScreen = false;
    final away = _timesAway;
    unawaited(
      _catchUp(backOnScreenRun).then((_) {
        if (_closed || _offScreen || away != _timesAway || value.follower) {
          return;
        }
        _emitState(
          value.copyWith(
            autoSyncStartedAt: Value(_restartAutoSync(value.autoSync)),
          ),
        );
      }),
    );
  }

  /// A sync of everything, named [what]: what the app missed while it was
  /// away, or without a network. Nobody pressed anything, so how it went is
  /// the log's and the pill's, as the automatic sync's is. In a tab that
  /// follows, the lead tab runs it — asked when this tab came back on
  /// screen, which that tab does not see; the network it hears itself.
  Future<void> _catchUp(String what) async {
    if (_closed) return;
    if (value.follower) {
      if (what == backOnScreenRun) {
        _leadership.ask(what);
        _log.add('$what: asked the tab that runs the sync', verbose: true);
      }
      return;
    }
    try {
      await _run(what, announce: false, trigger: SyncTrigger.auto);
    } on Object {
      // Said in the log and the pill.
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
        autoSyncStartedAt: value.follower
            ? const Value(null)
            : Value(_restartAutoSync(settings)),
      ),
    );
    await _settings?.setAutoSync(settings);
    if (value.follower) _leadership.ask(_askSettings);
    _log.add(
      settings.enabled
          ? 'Automatic sync on, ${describeInterval(settings.interval)}'
          : 'Automatic sync off — changes stay on this device until you '
                'press Send now, or the app catches up: back on screen, the '
                'network back',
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
    // A tab that follows sends nothing itself: the lead tab does.
    if (!value.follower) _engine.setPushOnEnqueue(enabled);
    _emitState(value.copyWith(pushOnChange: enabled));
    await _settings?.setPushOnChange(value: enabled);
    if (value.follower) _leadership.ask(_askSettings);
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

  /// Follows the backend's live feed — `/ws`, and socket.io's for
  /// [socketIoKinds] — or stops; remembered on this device.
  Future<void> setLiveUpdates({required bool enabled}) async {
    // A tab that follows opens no feed: the lead tab's wakes pull into the
    // database both read.
    if (!value.follower) {
      await live.setEnabled(enabled: enabled && _liveUpdatesAllowed);
      await socketIo?.setEnabled(enabled: enabled);
    }
    await _settings?.setLiveUpdates(value: enabled);
    if (value.follower) _leadership.ask(_askSettings);
  }

  // ---------------------------------------------------------------------
  // The buttons
  // ---------------------------------------------------------------------

  /// Pushes what is queued and pulls what changed. [announce] false leaves
  /// the state's message alone, for a caller that says how it went itself
  /// (the app bar's status).
  Future<SyncStats> sync({bool announce = true}) =>
      value.follower ? _askTheLead(syncRun) : _run(syncRun, announce: announce);

  /// Push only: delivers what is queued here.
  Future<SyncStats> sendNow() => value.follower
      ? _askTheLead(sendNowRun)
      : _run(sendNowRun, pullKinds: const {});

  /// Pull only: fetches what other devices did.
  Future<SyncStats> getChanges() => _run(getChangesRun, pushKinds: const {});

  /// A page of [kind] that a pull read held [count] rows of this device's
  /// own changes coming back — the server names this device as their
  /// writer. The run's summary counts them apart from what it received
  /// ([LastSyncSummary.echoes]): the wake of this device's own write pulls
  /// nothing, so the kind's next pull reads them again, and a burst of five
  /// changes elsewhere said "8 received" (QA round 4, N29). Told by the
  /// session's wire.
  void noteEchoes(String kind, int count) {
    if (count <= 0) return;
    _echoes.update(kind, (n) => n + count, ifAbsent: () => count);
  }

  /// A page of [kind] that a pull read held [count] rows of another device
  /// that this device had already as the server has them: read again,
  /// nothing changed. The run's summary counts them apart from what it
  /// received ([LastSyncSummary.readAgain]): a full resync said "5
  /// received" of five tags that were here (QA round 5, CT-2). Told by the
  /// session's wire.
  void noteReadAgain(String kind, int count) {
    if (count <= 0) return;
    _readAgain.update(kind, (n) => n + count, ifAbsent: () => count);
  }

  /// Forgets the cursors and reads everything again ([clearData]: after
  /// emptying the tables).
  ///
  /// Nothing tells the search index about any of this: the rows a pull
  /// writes reach the engine's queue through SQLite triggers.
  Future<SyncStats> fullResync({bool clearData = false}) => value.follower
      ? _askTheLead(fullResyncRun)
      : _call(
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
  }) => _engine.outbox.watchEntries(kinds: kinds, ids: ids);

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
      id: ++_callIds,
      what: what,
      kinds: kinds,
      trigger: trigger,
      underWay: {..._runs.keys},
      lastRunId: _lastRunId,
    );
    _calls.add(call);
    _note(call);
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
    _note(call, ended: true);
    _runs.removeWhere(
      (id, run) =>
          run.kinds.any(call.kinds.contains) &&
          (call.underWay.contains(id) ||
              (id > call.lastRunId && run.trigger == call.trigger)),
    );
    _settleIdle();
  }

  void _note(_Call call, {bool ended = false}) {
    if (_callNotes.isClosed) return;
    _callNotes.add(
      SyncCallNote(
        id: call.id,
        what: call.what,
        trigger: call.trigger,
        kinds: call.kinds,
        ended: ended,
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
    _Call call,
    SyncStats stats,
    SyncErrorInfo? firstError,
    int stuckOps, {
    required bool announce,
  }) {
    var forced = 0;
    var echoes = 0;
    var readAgain = 0;
    for (final kind in call.kinds) {
      forced += _forcedSent.remove(kind) ?? 0;
      echoes += _echoes.remove(kind) ?? 0;
      readAgain += _readAgain.remove(kind) ?? 0;
    }
    final summary = LastSyncSummary(
      what: call.what,
      at: _now(),
      stats: stats,
      stuckOps: stuckOps,
      firstError: firstError == null ? null : describeFailure(firstError),
      forced: forced,
      echoes: echoes,
      readAgain: readAgain,
    );
    _end(call);
    _outcome = SyncActivity.idle;
    _log.add(summary.headline);
    _emitState(
      value.copyWith(
        activity: _activity,
        progress: 1,
        lastSync: Value(summary),
        // Off screen the automatic sync waits: no countdown.
        autoSyncStartedAt: value.autoSync.enabled && !_offScreen
            ? Value(value.autoSyncStartedAt ?? _now())
            : const Value.absent(),
        message: announce
            ? Value(SyncRanMessage(summary))
            : const Value.absent(),
        running: _without(call.what),
      ),
    );
    _tell();
    // A pull over socket.io that waited for this device's full sync: this
    // call may have been it.
    final owed = _owedOverSocketIo;
    if (owed != null && !call.kinds.every(socketIoKinds.contains)) {
      _owedOverSocketIo = null;
      unawaited(_pullOverSocketIo(socketIoKinds, owed));
    }
  }

  void _failAndEmit(_Call call, Object error, {required bool announce}) {
    for (final kind in call.kinds) {
      _forcedSent.remove(kind);
      _echoes.remove(kind);
      _readAgain.remove(kind);
    }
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

  SyncEngine<AppDatabase> _buildEngine({String? owner}) {
    final engine = SyncEngine<AppDatabase>(
      db: _db,
      // The user this database is synced for: a database first used by
      // somebody else is refused before anything is sent.
      owner: owner,
      transport: RestTransport(
        base: _backendUrl,
        token: _token,
        // A request answered `401` — a token the server forgot, signed out,
        // expired — is sent again in the same run with a new one.
        refreshToken: _refreshToken,
        client: _client,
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
      ),
      tables: [todoTable, noteTable, ..._extraTables],
      config: SyncConfig(
        // Todos ask the user; notes, below, settle themselves.
        conflictStrategy: ConflictStrategy.manual,
        conflictResolver: conflicts.resolve,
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

  /// The engine of [socketIoKinds], or `null` without them: the same
  /// transport, token and client as the session's engine, and it only pulls
  /// ([_pullOverSocketIo]) — what is queued of these kinds is another
  /// engine's to send (the readings' batches, `ReadingsSync`).
  ///
  /// Never due for a full resync by its own clock: the gate's markers are
  /// the database's, and a full resync is the session's engine's to run.
  SyncEngine<AppDatabase>? _buildWakeEngine({String? owner}) {
    if (_socketIoTables.isEmpty) return null;
    final engine = SyncEngine<AppDatabase>(
      db: _db,
      // The same user's engine on the same database: the claim holds.
      owner: owner,
      transport: RestTransport(
        base: _backendUrl,
        token: _token,
        refreshToken: _refreshToken,
        client: _client,
        maxRetries: _maxRetries,
        backoffMin: const Duration(milliseconds: 250),
        backoffMax: const Duration(seconds: 1),
        requestTimeout: _requestTimeout,
      ),
      tables: _socketIoTables,
      config: SyncConfig(
        pageSize: pageSize,
        fullResyncInterval: const Duration(days: 365 * 1000),
        clock: () => DateTime.now().add(_clockSkew),
      ),
    );
    _wakeEvents = engine.events.listen(_forwardWakeEvent);
    return engine;
  }

  /// An event of [socketIoKinds]' engine, told as this service's ([events],
  /// which the sync log follows) — its runs under ids of their own, below
  /// zero: the session's engine numbers its runs from 0 as well, and the log
  /// knows a run by its id. Its runs are not this service's to follow: the
  /// call they are made for says when they end ([_pullOverSocketIo]).
  void _forwardWakeEvent(SyncEvent event) {
    final told = switch (event) {
      SyncRunStarted() => SyncRunStarted(
        runId: wakeRunId(event.runId),
        kinds: event.kinds,
        push: event.push,
        pull: event.pull,
        trigger: event.trigger,
      ),
      SyncCompleted(:final runId?) => SyncCompleted(
        event.took,
        event.at,
        stats: event.stats,
        runId: wakeRunId(runId),
        kinds: event.kinds,
        push: event.push,
        pull: event.pull,
        trigger: event.trigger,
      ),
      _ => event,
    };
    if (!_events.isClosed) _events.add(told);
    switch (event) {
      case PullPageProcessedEvent(
        :final kind,
        :final pageSize,
        :final totalDone,
      ):
        _log.add('Pulled a page of $pageSize $kind ($totalDone so far)');
      case SyncErrorEvent(:final phase, :final error):
        _log.add(_describeSyncError(phase, error), level: SyncLogLevel.error);
      default:
        break;
    }
  }

  /// The id a run of [socketIoKinds]' engine is told under: below zero,
  /// where the session's engine has none.
  static int wakeRunId(int runId) => -1 - runId;

  /// Starts the automatic sync as [settings] say, and returns when its
  /// timer started — `null` when it is off. Emits nothing.
  ///
  /// The timer is the service's, not the engine's `startAuto`: its runs are
  /// calls of the service's own, whose future says when one ended — also
  /// when it failed, which the events do not say of a run by its `runId`.
  /// They carry `SyncTrigger.auto` all the same. Off screen it waits: the
  /// catch-up when the app is back starts it ([_cameBackOnScreen]).
  DateTime? _restartAutoSync(AutoSyncSettings settings) {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!settings.enabled || _closed || _offScreen) return null;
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
  Future<void> _pullBecauseServerSaidSo(
    Set<String> woken, {
    String what = liveUpdateRun,
  }) async {
    final pull = woken.intersection(kinds);
    if (pull.isEmpty || _closed) return;
    await _until(
      () =>
          !_runs.values.any((run) => run.pull && run.kinds.any(pull.contains)),
    );
    if (_closed) return;
    // Named as the run a wake starts: the sync log calls it a live update.
    await _run(
      what,
      pushKinds: const {},
      pullKinds: pull,
      announce: false,
      trigger: SyncTrigger.wake,
    );
  }

  /// A pull of [woken] — of [socketIoKinds] — because the socket.io feed
  /// said they changed ([socketIoUpdateRun]), or connected
  /// ([socketIoCatchUpRun]): a call of this service's own, over the engine
  /// of those kinds, which only pulls.
  ///
  /// It waits for what this service is doing, then looks at the full
  /// resync's markers, which are the database's: a pull of these kinds
  /// while this device never finished a full sync, or one is under way,
  /// would be taken by their engine for that full resync — of its own kinds
  /// alone — and marked done for every kind. Then the pull waits for the
  /// session's: it is run when one of this service's calls ends well
  /// ([_owedOverSocketIo]), which a sync that pulls is the full resync of.
  /// What it does not shut out: a full resync of the session's that starts
  /// between the markers read here and the engine's own reading of them,
  /// microseconds later — a timer or a button in that moment, with a
  /// resync due.
  Future<void> _pullOverSocketIo(Set<String> woken, String what) async {
    final engine = _wakeEngine;
    final pull = woken.intersection(socketIoKinds);
    if (engine == null || pull.isEmpty || _closed) return;
    await _until(() => !_working);
    if (_closed) return;
    if (await _fullResyncDue() case final due?) {
      // A catch-up stands for any wake: it pulls every kind.
      if (_owedOverSocketIo != socketIoCatchUpRun) _owedOverSocketIo = what;
      _log.add(
        "$what: waits for this device's $due — the ${pull.join(', ')} are "
        'pulled after it',
        verbose: true,
      );
      return;
    }
    try {
      await _call(
        what,
        kinds: pull,
        trigger: SyncTrigger.wake,
        announce: false,
        work: () => engine.syncRun(
          pushKinds: const {},
          pullKinds: pull,
          trigger: SyncTrigger.wake,
        ),
      );
    } on Object {
      // Said in the log and the pill.
    }
  }

  /// Whether a pull now would meet the engine's full-resync gate, in words —
  /// no full resync ever finished on this database, or one is under way or
  /// was cut off, which the session's next sync carries on — or `null`
  /// when it would not. The engine of [socketIoKinds] is never due by its
  /// own clock (`_buildWakeEngine`).
  Future<String?> _fullResyncDue() async {
    final cursors = CursorService(_db);
    if (await cursors.getLastFullResync() == null) return 'first full sync';
    if (await cursors.isFullResyncInProgress()) return 'full sync under way';
    return null;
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
        // This device's version or a merge is written onto the server, and
        // the event comes once the server took it: sent.
        if (resolution is AcceptClient || resolution is AcceptMerged) {
          _forcedSent.update(conflict.kind, (n) => n + 1, ifAbsent: () => 1);
        }
        _log.add(
          'Resolved: ${conflict.kind}/${conflict.entityId} -> '
          '${_resolutionWords(resolution)}',
        );
      // Every event is named in words: `'$event'` of an event without a
      // `toString` of its own printed `Instance of 'minified:vo'` in a
      // release build on the web after every push (QA 2026-09-28 F10). The
      // switch is exhaustive — `SyncEvent` is sealed — so a new event is
      // named here before it can be logged.
      case ConflictUnresolvedEvent(:final conflict, :final reason):
        _log.add(
          'Not resolved: ${conflict.kind}/${conflict.entityId} — $reason',
          verbose: true,
        );
      case DataMergedEvent(:final kind, :final entityId):
        _log.add('Merged: $kind/$entityId', verbose: true);
      case PushBatchProcessedEvent(
        :final batchSize,
        :final successCount,
        :final errorCount,
        :final conflictCount,
      ):
        log(
          LogTopic.sync,
          'Pushed a batch of $batchSize: $successCount ok'
          '${errorCount == 0 ? '' : ', $errorCount failed'}'
          '${conflictCount == 0 ? '' : ', $conflictCount in conflict'}',
          level: LogLevel.verbose,
        );
    }
  }

  /// How a conflict was settled, in words — never a type's name, which a
  /// release build on the web minifies.
  static String _resolutionWords(ConflictResolution resolution) =>
      switch (resolution) {
        AcceptServer() => "the server's version",
        AcceptClient() => "this device's version",
        AcceptMerged() => 'a merge',
        DeferResolution() => 'deferred',
        DiscardOperation() => 'the change dropped',
      };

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
    // Nothing catches up any more: the binding lets go of the one handler,
    // the network's stream of the other.
    _lifecycle?.dispose();
    _networkHandler?.dispose();
    _autoTimer?.cancel();
    _autoTimer = null;
    _askToSend?.cancel();
    _leadership.leads.removeListener(_leadsChanged);
    unawaited(_askedSubscription?.cancel());
    unawaited(_toldSubscription?.cancel());
    _stopTellingLive?.call();
    _stopFollowingNetwork();
    _stopFollowingConflicts();
    await live.close();
    await socketIo?.close();
    _owedOverSocketIo = null;
    _settleIdle();
    // Bounded: every request of a run has its own timeout, so a run still
    // going after this is not going to end by itself.
    await _idle?.future.timeout(_closeTimeout, onTimeout: () {});
    // Stopped at once; what their futures wait for is the streams cleaning
    // up, which a widget test's fake clock may never get to.
    unawaited(_pendingCounts?.cancel());
    unawaited(_stuckCounts?.cancel());
    unawaited(_engineEvents?.cancel());
    unawaited(_wakeEvents?.cancel());
    _engine.dispose();
    _wakeEngine?.dispose();
    // The lead goes with the session: another tab of the device takes it.
    await _leadership.close();
    unawaited(_events.close());
    unawaited(_callNotes.close());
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
    required this.id,
    required this.what,
    required this.kinds,
    required this.trigger,
    required this.underWay,
    required this.lastRunId,
  });

  /// Which call, for the sync log.
  final int id;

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
