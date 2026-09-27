import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../database/database.dart';
import '../repositories/settings_repository.dart';
import '../sync/note_sync.dart';
import 'auto_sync.dart';
import 'conflict_handler.dart';
import 'item_sync_state_store.dart';
import 'live_feed_socket.dart';
import 'live_updates.dart';
import 'network_switch.dart';
import 'notes_conflict_policy.dart';
import 'sync_failure.dart';

/// Extracts user-friendly error message from exception.
String _sanitizeError(Object error) {
  final message = error.toString();
  if (message.contains('SocketException') ||
      message.contains('ClientException')) {
    return 'Network connection failed. Check your internet connection.';
  }
  if (message.contains('TimeoutException')) {
    return 'Request timed out. Server may be slow or unavailable.';
  }
  if (message.contains('HandshakeException')) {
    return 'Secure connection failed. Check server certificate.';
  }
  if (message.contains('FormatException')) {
    return 'Server returned invalid data.';
  }
  if (message.length > 100) {
    return 'Sync failed. Please try again.';
  }
  return message;
}

/// A sync error the way the sync log shows it: the phase, and all of the
/// text — which [_sanitizeError] shortens for the panel.
String _describeSyncError(SyncPhase phase, Object error) {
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

/// What the last run of a sync did.
@immutable
class LastSyncSummary {
  const LastSyncSummary({
    required this.what,
    required this.at,
    required this.stats,
    required this.stuckOps,
    this.firstError,
  });

  /// `Sync`, `Send now`, `Get changes`, `Full resync`, `Automatic sync`.
  final String what;
  final DateTime at;
  final SyncStats stats;
  final int stuckOps;
  final FailureReason? firstError;

  String get headline =>
      '$what — ${stats.pushed} sent, ${stats.pulled} received, '
      '${stats.conflicts} conflicts, ${stats.errors} errors';
}

/// Service for synchronizing todos and notes with the server.
///
/// Owns the [SyncEngine] and everything the sync panel drives: automatic
/// sync and its countdown, "send right after every change", the manual
/// buttons and the stuck list.
///
/// One service per signed-in user: it syncs that user's database with that
/// user's token, and [close] ends it before another user's service starts.
class SyncService extends ChangeNotifier {
  /// [token] gives the `Authorization` header for each request (the
  /// transport asks before every pull and push); without it requests carry
  /// none. [onUnauthorized] is called when the server refuses it with `401`
  /// — its job is to get a new one, which the next request then carries.
  /// [userId] is whose `/ws` wakes to follow; with [liveUpdates] false the
  /// feed stays off whatever the settings say, and [connectLiveFeed] opens
  /// it (tests hand in a fake). [client] is what the requests go through,
  /// underneath [networkSwitch] — the device's, which the feed's socket goes
  /// through as well.
  SyncService({
    required AppDatabase db,
    required String baseUrl,
    required ConflictHandler conflictHandler,
    required this.todoSync,
    SyncableTable<Note>? noteSync,
    this.settings,
    NetworkSwitch? networkSwitch,
    AuthTokenProvider? token,
    this._onUnauthorized,
    String? userId,
    http.Client? client,
    bool liveUpdates = true,
    ChannelFactory? connectLiveFeed,
    int maxRetries = 1,
    int maxPushRetries = 5,
  }) : _db = db,
       _conflictHandler = conflictHandler,
       _liveUpdatesAllowed = liveUpdates,
       networkSwitch = networkSwitch ?? NetworkSwitch() {
    _noteSync = noteSync ?? noteSyncTable(db);
    _transport = RestTransport(
      base: Uri.parse(baseUrl),
      token: token ?? () async => '',
      client: SwitchableClient(this.networkSwitch, inner: client),
      maxRetries: maxRetries,
      // An interactive app must answer "Send now" quickly, also when it
      // cannot get through. RestTransport's defaults (5 retries backing off
      // 1 s → 16 s) are meant for unattended background syncs: a tap without
      // a connection kept this screen "Syncing…" for about a minute — 31 s
      // for the push, then 31 s for the pull. Nothing is lost by giving up
      // sooner: the change stays queued and the next sync (or live update,
      // or tap) tries again.
      backoffMin: const Duration(milliseconds: 250),
      backoffMax: const Duration(seconds: 1),
      requestTimeout: const Duration(seconds: 10),
    );
    _maxPushRetries = maxPushRetries;

    _buildEngine();

    itemStates = ItemSyncStateStore(
      db: db,
      maxTryCount: const SyncConfig().maxOutboxTryCount,
      conflictedItems: () => conflictHandler.conflictedItems,
    );
    conflictHandler.addListener(itemStates.conflictsChanged);

    live = LiveUpdates(
      backendUrl: Uri.parse(baseUrl),
      userId: userId,
      onChanged: (kind) => _pullBecauseServerSaidSo({kind}),
      // What changed while the feed was down is not sent again.
      onReconnected: () => _pullBecauseServerSaidSo(kinds),
      connect: (url) => _openFeed(url, connectLiveFeed),
      log: (message) => _conflictHandler.logEvent(message),
    );
    live.addListener(notifyListeners);
    this.networkSwitch.addListener(_networkSwitched);
  }

  final AppDatabase _db;
  final ConflictHandler _conflictHandler;
  final Future<void> Function()? _onUnauthorized;
  final bool _liveUpdatesAllowed;

  /// The sign-in a `401` set off, while it runs: the rest of the batch's
  /// `401`s wait for it instead of starting their own.
  Future<void>? _signingInAgain;

  /// Completes when the sync that is running now has finished; `null`
  /// while none is.
  Completer<void>? _idle;

  /// How long [close] waits for a sync that is under way.
  static const _closeTimeout = Duration(seconds: 30);

  bool _closed = false;

  /// The todo table registered with the engine.
  final SyncableTable<Todo> todoSync;

  /// Where this device's panel settings live; `null` in tests.
  final SettingsRepository? settings;

  /// The client-side "airplane mode" the Sync lab flips.
  final NetworkSwitch networkSwitch;

  late final SyncableTable<Note> _noteSync;
  late final RestTransport _transport;
  late final int _maxPushRetries;
  late SyncEngine<AppDatabase> _engine;
  StreamSubscription<SyncEvent>? _engineSubscription;

  /// Per-item sync states for the chips on every card.
  late final ItemSyncStateStore itemStates;

  /// The backend's live change feed.
  late final LiveUpdates live;

  /// The live feed's socket, the last one opened.
  WebSocketChannel? _feed;

  StreamSubscription<int>? _pendingSubscription;
  StreamSubscription<int>? _stuckSubscription;

  /// Events are forwarded through our own stream: the engine is rebuilt when
  /// "send right after every change" is toggled, and a rebuild closes its
  /// stream underneath anybody listening to it.
  final _events = StreamController<SyncEvent>.broadcast();
  Stream<SyncEvent> get events => _events.stream;

  /// The retry budget after which an operation counts as stuck.
  int get maxOutboxTryCount => const SyncConfig().maxOutboxTryCount;

  SyncStatus _status = SyncStatus.idle;
  SyncStatus get status => _status;

  String? _error;
  String? get error => _error;

  SyncStats? _lastStats;
  SyncStats? get lastStats => _lastStats;

  LastSyncSummary? _lastSync;
  LastSyncSummary? get lastSync => _lastSync;

  double _progress = 0;
  double get progress => _progress;

  bool get isSyncing => _status == SyncStatus.syncing;

  int _pendingCount = 0;

  /// Operations still waiting in the outbox, stuck ones included.
  int get pendingCount => _pendingCount;

  int _stuckCount = 0;

  /// Operations that ran out of retries.
  int get stuckCount => _stuckCount;

  AutoSyncSettings _autoSync = AutoSyncSettings.off;
  AutoSyncSettings get autoSync => _autoSync;

  DateTime? _autoSyncStartedAt;

  /// When the next automatic sync is due, or `null` when it is off.
  Duration? timeUntilNextAutoSync([DateTime? now]) => timeUntilNextSync(
    settings: _autoSync,
    startedAt: _autoSyncStartedAt,
    now: now ?? DateTime.now(),
  );

  bool _pushOnChange = false;

  /// Whether a write is pushed right away instead of waiting for a sync.
  bool get pushOnChange => _pushOnChange;

  /// How long the engine waits after a write before pushing, so a burst of
  /// edits becomes one request.
  Duration get pushDebounce => const SyncConfig().enqueuePushDebounce;

  ConflictHandler get conflictHandler => _conflictHandler;

  /// The kinds this app syncs.
  static const kinds = {'todos', 'notes'};

  // ---------------------------------------------------------------------
  // Engine lifecycle
  // ---------------------------------------------------------------------

  void _buildEngine() {
    _engine = SyncEngine<AppDatabase>(
      db: _db,
      transport: _transport,
      tables: [todoSync, _noteSync],
      config: SyncConfig(
        // Todos ask the user; see `tableConflictConfigs` for notes.
        conflictStrategy: ConflictStrategy.manual,
        pageSize: 500,
        maxPushRetries: _maxPushRetries,
        conflictResolver: _conflictHandler.resolve,
        pushOnEnqueue: _pushOnChange,
      ),
      tableConflictConfigs: {
        // Notes settle themselves. This is `manual` with an automatic
        // resolver rather than `ConflictStrategy.autoPreserve` because
        // `autoPreserve` cannot resolve a conflicting delete — see
        // `notes_conflict_policy.dart`.
        'notes': TableConflictConfig(
          strategy: ConflictStrategy.manual,
          resolver: (conflict) => resolveNoteConflict(
            conflict,
            log: (message) => _conflictHandler.logEvent(message),
          ),
        ),
      },
    );
    _engineSubscription = _engine.events.listen(_handleEvent);
  }

  /// Rebuilds the engine, which is the only way to change a [SyncConfig].
  Future<void> _rebuildEngine() async {
    // A sync in flight holds the old engine; let it finish first, otherwise
    // its completion lands on a disposed event stream.
    while (isSyncing) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final wasAuto = _autoSync.enabled;
    await _engineSubscription?.cancel();
    _engine
      ..stopAuto()
      ..dispose();
    _buildEngine();
    if (wasAuto) _applyAutoSync();
  }

  // ---------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------

  /// Starts everything that talks to the outside world.
  ///
  /// Nothing in the constructor opens a socket, a timer or a database
  /// stream: a service that starts real work the moment it is built cannot
  /// be built inside a widget test, and hides the app's startup order. `main`
  /// calls this once, after the providers are in place.
  Future<void> start() async {
    _pendingSubscription ??= _db.watchOutboxCount().listen(
      (count) => _update(() => _pendingCount = count),
    );
    _stuckSubscription ??= _db
        .watchStuckOutboxCount(minTryCount: maxOutboxTryCount)
        .listen((count) => _update(() => _stuckCount = count));
    itemStates.start();
    await _loadSettings();
  }

  /// Restores this device's panel settings and starts what they ask for.
  Future<void> _loadSettings() async {
    final settings = this.settings;
    if (settings != null) {
      _autoSync = AutoSyncSettings(
        enabled: await settings.readBool(
          SettingKeys.autoSyncEnabled,
          orElse: false,
        ),
        interval: Duration(
          seconds: await settings.readInt(
            SettingKeys.autoSyncSeconds,
            orElse: 60,
          ),
        ),
      );
      _pushOnChange = await settings.readBool(
        SettingKeys.pushOnChange,
        orElse: false,
      );
      if (_pushOnChange) await _rebuildEngine();
      await live.setEnabled(
        value:
            _liveUpdatesAllowed &&
            await settings.readBool(SettingKeys.liveUpdates, orElse: true),
      );
    } else {
      await live.setEnabled(value: _liveUpdatesAllowed);
    }
    _applyAutoSync();
    notifyListeners();
  }

  Future<void> setAutoSync(AutoSyncSettings value) async {
    _autoSync = value;
    _applyAutoSync();
    await settings?.writeBool(
      SettingKeys.autoSyncEnabled,
      value: value.enabled,
    );
    await settings?.writeInt(
      SettingKeys.autoSyncSeconds,
      value.interval.inSeconds,
    );
    _conflictHandler.logEvent(
      value.enabled
          ? 'Automatic sync on, ${describeInterval(value.interval)}'
          : 'Automatic sync off — changes stay on this device until you '
                'press Send now',
    );
    notifyListeners();
  }

  void _applyAutoSync() {
    _engine.stopAuto();
    if (_autoSync.enabled) {
      _engine.startAuto(interval: _autoSync.interval);
      _autoSyncStartedAt = DateTime.now();
    } else {
      _autoSyncStartedAt = null;
    }
  }

  Future<void> setPushOnChange({required bool value}) async {
    if (_pushOnChange == value) return;
    _pushOnChange = value;
    await _rebuildEngine();
    await settings?.writeBool(SettingKeys.pushOnChange, value: value);
    _conflictHandler.logEvent(
      value
          ? 'Every change is now sent about '
                '${pushDebounce.inMilliseconds} ms after you make it'
          : 'Changes now wait for a sync',
    );
    notifyListeners();
  }

  Future<void> setLiveUpdates({required bool value}) async {
    await live.setEnabled(value: value);
    await settings?.writeBool(SettingKeys.liveUpdates, value: value);
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // The buttons
  // ---------------------------------------------------------------------

  /// Push and pull.
  Future<SyncStats> sync() => _run('Sync');

  /// Push only: deliver what is queued here.
  Future<SyncStats> sendNow() => _run('Send now', pullKinds: const {});

  /// Pull only: fetch what other devices did.
  Future<SyncStats> getChanges() => _run('Get changes', pushKinds: const {});

  /// Forgets the cursors and reads everything again.
  ///
  /// Nothing tells the search index about any of this: the rows a pull writes
  /// go through SQLite triggers into the engine's queue, which is why there
  /// is no `search.refresh()` here any more.
  Future<SyncStats> fullResync({bool clearData = false}) async {
    _begin();
    // `fullResync` answers with the totals only. What went wrong on the way
    // — a pulled row this device could not store, say — is read off the
    // events while it runs, the way `syncRun` reads it for the other
    // buttons, so that the panel says why here too.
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
      _finish('Full resync', stats, firstError, stuck);
      return stats;
    } on Object catch (e) {
      _fail(e);
      rethrow;
    } finally {
      await errors.cancel();
    }
  }

  Future<SyncStats> _run(
    String what, {
    Set<String>? pushKinds,
    Set<String>? pullKinds,
  }) async {
    _begin();
    try {
      final result = await _engine.syncRun(
        pushKinds: pushKinds,
        pullKinds: pullKinds,
      );
      _finish(what, result.stats, result.firstError, result.stuckOpsCount);
      return result.stats;
    } on Object catch (e) {
      _fail(e);
      rethrow;
    }
  }

  void _begin() {
    _setStatus(SyncStatus.syncing);
    _error = null;
    _progress = 0;
    notifyListeners();
  }

  void _finish(
    String what,
    SyncStats stats,
    SyncErrorInfo? firstError,
    int stuckOps,
  ) {
    _lastStats = stats;
    _lastSync = LastSyncSummary(
      what: what,
      at: DateTime.now(),
      stats: stats,
      stuckOps: stuckOps,
      firstError: firstError == null ? null : describeFailure(firstError),
    );
    _setStatus(SyncStatus.idle);
    _progress = 1;
    if (_autoSync.enabled) _autoSyncStartedAt ??= DateTime.now();
    _conflictHandler.logEvent(_lastSync!.headline);
    notifyListeners();
  }

  void _fail(Object e) {
    _error = _sanitizeError(e);
    _setStatus(SyncStatus.error);
    _conflictHandler.logEvent(
      'Sync failed: $_error',
      level: SyncLogLevel.error,
    );
    notifyListeners();
  }

  /// Starts automatic sync at the given interval.
  ///
  /// The panel goes through [setAutoSync], which also remembers the choice;
  /// this is the plain version for tests and for code that just wants the
  /// timer running.
  void startAuto({Duration interval = const Duration(minutes: 5)}) {
    _autoSync = AutoSyncSettings(enabled: true, interval: interval);
    _applyAutoSync();
    _conflictHandler.logEvent('Auto-sync started (interval: $interval)');
    notifyListeners();
  }

  /// Stops automatic sync.
  void stopAuto() {
    _autoSync = _autoSync.copyWith(enabled: false);
    _applyAutoSync();
    _conflictHandler.logEvent('Auto-sync stopped');
    notifyListeners();
  }

  /// Gets pending operation count.
  ///
  /// [pendingCount] is the same number kept live for the UI; this reads it
  /// on demand.
  Future<int> getPendingCount() async {
    final ops = await _db.takeOutbox();
    return ops.length;
  }

  /// The operations that ran out of retries.
  Future<List<Op>> stuckOperations() => _engine.getStuckOperations();

  /// Puts stuck operations back in the queue with a fresh budget.
  Future<void> retryStuck() async {
    await _engine.retryStuckOperations();
    _conflictHandler.logEvent('Stuck changes put back in the queue');
    notifyListeners();
  }

  /// Throws stuck operations away, and puts their rows back the way the
  /// server has them — the engine fetches each one (a row the server does
  /// not have is removed). An operation whose row cannot be fetched, with no
  /// connection, is kept.
  Future<void> discardStuck() async {
    await _engine.dropStuckOperations();
    _conflictHandler.logEvent(
      'Stuck changes discarded',
      level: SyncLogLevel.warning,
    );
    notifyListeners();
  }

  /// Checks server health.
  Future<bool> checkHealth() async {
    try {
      return await _transport.health();
    } on Object {
      return false;
    }
  }

  /// Triggers server-side simulation endpoint — for this service's user,
  /// whose token it carries: the backend arms a hook for the user who asks.
  Future<void> triggerServerSimulation(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    try {
      final uri = Uri.parse('${_transport.base}$endpoint');
      final authorization = await _transport.token();
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          if (authorization.isNotEmpty) 'Authorization': authorization,
        },
        body: jsonEncode(body),
      );

      if (response.statusCode >= 400) {
        throw Exception('Server returned ${response.statusCode}');
      }

      _conflictHandler.logEvent(
        'Server simulation triggered: $endpoint',
        level: SyncLogLevel.warning,
      );
    } on Object catch (e) {
      _conflictHandler.logEvent(
        'Simulation failed: $e',
        level: SyncLogLevel.error,
      );
      rethrow;
    }
  }

  /// Opens the live feed's socket through the lab's network switch, like
  /// every other request of this device: while it is off, opening one fails
  /// the way it does without a network, and the feed says "reconnecting…"
  /// and keeps retrying until it is on again. [connect] is the tests'; the
  /// app opens it the way the wake listener would ([openLiveFeedSocket]).
  WebSocketChannel _openFeed(Uri url, ChannelFactory? connect) {
    if (!networkSwitch.online) {
      throw WebSocketChannelException(
        'No connection (switched off in the Sync lab)',
      );
    }
    return _feed = (connect ?? openLiveFeedSocket)(url);
  }

  /// Switching the connection off drops the socket that is open, as losing
  /// the network does.
  void _networkSwitched() {
    if (networkSwitch.online) return;
    final feed = _feed;
    _feed = null;
    unawaited(feed?.sink.close());
  }

  /// A pull of [kinds], because the server said they changed — or, after
  /// the feed reconnected, because anything may have.
  ///
  /// A sync that is running already may have pulled before the change, so
  /// this one waits for it instead of being dropped; the feed runs one such
  /// pull at a time.
  Future<void> _pullBecauseServerSaidSo(Set<String> kinds) async {
    while (isSyncing && !_closed) {
      final idle = _idle;
      if (idle == null) break;
      await idle.future;
    }
    if (_closed) return;
    await _run('Live update', pushKinds: const {}, pullKinds: kinds);
  }

  void _handleEvent(SyncEvent event) {
    _events.add(event);

    switch (event) {
      case SyncStarted(:final phase):
        _setStatus(SyncStatus.syncing);
        _progress = 0;
        _conflictHandler.logEvent('Sync $phase started...');
        notifyListeners();

      case SyncProgress(:final done, :final total):
        if (total > 0) {
          _progress = done / total;
          notifyListeners();
        }

      case SyncCompleted(:final stats):
        _lastStats = stats;
        _setStatus(SyncStatus.idle);
        _progress = 1;
        notifyListeners();

      case SyncErrorEvent(:final phase, :final error, :final errorInfo):
        _error = _sanitizeError(error);
        _setStatus(SyncStatus.error);
        notifyListeners();
        _signInAgainIfRefused(errorInfo);
        // The whole text, not the panel's summary of it: for a pulled row
        // this device could not store, the engine names the row's id in it,
        // and this line is the only place that says which row never arrived.
        _conflictHandler.logEvent(
          _describeSyncError(phase, error),
          level: SyncLogLevel.error,
        );

      case OperationPushedEvent(
        :final kind,
        :final entityId,
        :final operationType,
      ):
        _conflictHandler.logEvent('$operationType $kind: $entityId');

      case OperationFailedEvent(:final opId, :final errorInfo, :final kind):
        // The precise reason, while it is still in memory; the outbox only
        // keeps the message as a string.
        itemStates.recordFailure(opId, errorInfo);
        _signInAgainIfRefused(errorInfo);
        _conflictHandler.logEvent(
          '$kind: ${describeFailure(errorInfo).words}',
          level: SyncLogLevel.warning,
        );

      case CacheUpdateEvent(:final kind, :final upserts, :final deletes):
        _conflictHandler.logEvent(
          'Cache: $kind - $upserts upserts, $deletes deletes',
        );

      case ConflictDetectedEvent(:final conflict):
        _conflictHandler.logEvent(
          'Conflict: ${conflict.kind}/${conflict.entityId}',
          level: SyncLogLevel.warning,
        );

      case ConflictResolvedEvent(:final conflict, :final resolution):
        _conflictHandler.logEvent(
          'Resolved: ${conflict.kind}/${conflict.entityId} -> '
          '${resolution.runtimeType}',
        );

      default:
        if (kDebugMode) {
          debugPrint('SyncEvent: $event');
        }
    }
  }

  void _update(VoidCallback change) {
    change();
    notifyListeners();
  }

  void _setStatus(SyncStatus status) {
    _status = status;
    if (status == SyncStatus.syncing) {
      _idle ??= Completer<void>();
    } else {
      _idle?.complete();
      _idle = null;
    }
  }

  /// Gets a new token when the server refused this one — expired, signed
  /// out, or forgotten by a restarted server.
  ///
  /// Nothing is retried here: the refused operations are waiting to retry
  /// (a `401` never counts against them), and the next sync — automatic, a
  /// live update, a button — asks the transport for a token and gets the
  /// new one.
  void _signInAgainIfRefused(SyncErrorInfo info) {
    final signIn = _onUnauthorized;
    if (signIn == null || info.statusCode != 401 || _closed) return;
    if (_signingInAgain != null) return;
    _conflictHandler.logEvent(
      'The server refused the sign-in; signing in again',
    );
    _signingInAgain = signIn().whenComplete(() => _signingInAgain = null);
  }

  /// Ends this service and waits until nothing it started is still running:
  /// automatic sync and the live feed stop, the sync that is under way is
  /// let finish, then the engine goes.
  ///
  /// What a switch of user does before the database closes. A sync blocked
  /// on a conflict dialog would never finish — close the conflict handler
  /// first, so it defers instead of waiting for an answer.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _engine.stopAuto();
    _autoSyncStartedAt = null;
    await live.setEnabled(value: false);
    // Bounded: every request of a run has its own timeout, so a run that is
    // still going after this is not going to end by itself.
    await _idle?.future.timeout(_closeTimeout, onTimeout: () {});
    await _signingInAgain?.timeout(_closeTimeout, onTimeout: () {});
    dispose();
  }

  @override
  void dispose() {
    networkSwitch.removeListener(_networkSwitched);
    _pendingSubscription?.cancel();
    _stuckSubscription?.cancel();
    _engineSubscription?.cancel();
    _conflictHandler.removeListener(itemStates.conflictsChanged);
    live
      ..removeListener(notifyListeners)
      ..dispose();
    itemStates.dispose();
    _events.close();
    _engine.dispose();
    super.dispose();
  }
}

/// Sync status states.
enum SyncStatus {
  /// Not syncing, ready for sync.
  idle,

  /// Currently syncing.
  syncing,

  /// Last sync failed.
  error,
}
