import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';

/// The sync of one signed-in session: the engine over the user's database,
/// and the backend's live feed that wakes it.
///
/// The engine is the library's own `SyncEngine` with the REST transport;
/// the feed is `sync_socket_wake_listener`'s, the way any app of the
/// library would wire them. The kinds it syncs are the ones [tables]
/// registers — the demo's todos and notes are among them once their screens
/// are ported; a wake for a kind the engine does not know pulls nothing.
///
/// The app bar reads three things from here: [events], [link] and
/// [watchQueued].
final class SessionSync {
  SessionSync({
    required AppDatabase db,
    required Uri backendUrl,
    required UserCredentials credentials,
    required this.userId,
    List<SyncableTable<dynamic>> tables = const [],
    http.Client? client,
    this.liveUpdates = true,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
  }) : _db = db,
       kinds = {for (final table in tables) table.kind} {
    engine = SyncEngine<AppDatabase>(
      db: db,
      transport: RestTransport(
        base: backendUrl,
        token: credentials.authorization,
        client: client,
        // An interactive app answers "sync now" quickly, also when it cannot
        // get through: the change stays queued, and the next sync — a wake,
        // a tap — tries again.
        maxRetries: 1,
        backoffMin: const Duration(milliseconds: 250),
        backoffMax: const Duration(seconds: 1),
        requestTimeout: const Duration(seconds: 10),
      ),
      tables: tables,
    );
    _engineEvents = engine.events.listen(_logEvent);
    liveFeed = SocketWakeListener<AppDatabase>.channel(
      channel: WebSocketWakeChannel(
        url: backendUrl.replace(
          scheme: backendUrl.scheme == 'https' ? 'wss' : 'ws',
          path: '/ws',
        ),
        parse: _readWake,
        connector: connectLiveFeed == null
            ? null
            : (url, _) => connectLiveFeed(url),
        // Where the app runs on dart:io, a connection that died without a
        // close — a laptop that slept — is noticed within a minute.
        pingInterval: const Duration(seconds: 30),
      ),
      onWake: _pullWoken,
      catchUp: _catchUp,
      reconnectionDelay: const Duration(seconds: 1),
      reconnectionDelayMax: const Duration(seconds: 30),
      logger: (message) => log(LogTopic.sync, message, level: LogLevel.debug),
      onError: (error, stackTrace, [context]) => log(
        LogTopic.sync,
        'Live updates: ${context ?? 'failed'}',
        level: LogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      ),
    );
    liveFeed.status.addListener(_logLink);
  }

  /// Whose changes the feed wakes this session for.
  final String userId;

  /// The kinds the engine syncs.
  final Set<String> kinds;

  /// Whether the session follows the backend's `/ws` feed.
  final bool liveUpdates;

  final AppDatabase _db;
  late final SyncEngine<AppDatabase> engine;
  late final SocketWakeListener<AppDatabase> liveFeed;
  late final StreamSubscription<SyncEvent> _engineEvents;
  bool _closed = false;

  /// What the engine does: runs starting and ending, their errors.
  Stream<SyncEvent> get events => engine.events;

  /// How the live feed's connection stands.
  ValueListenable<WakeLinkStatus> get link => liveFeed.status;

  /// The changes waiting in this user's outbox, as they come and go.
  Stream<int> watchQueued() => _db.watchOutboxCount();

  /// Opens the live feed, unless the session does without it.
  Future<void> start() async {
    if (liveUpdates) await liveFeed.start();
  }

  /// Pushes what is queued and pulls what changed, now.
  Future<SyncStats> syncNow() => engine.sync();

  /// A `changed` frame for one of this user's kinds wakes the engine; one
  /// that names another user, or a kind the engine does not sync, does not.
  WakeMessage? _readWake(Object? message) {
    if (message is! String) return null;
    final Object? frame;
    try {
      frame = jsonDecode(message);
    } on FormatException {
      return null;
    }
    if (frame is! Map<String, Object?> || frame['type'] != 'changed') {
      return null;
    }
    final kind = frame['kind'];
    final owner = frame['userId'];
    if (kind is! String || (owner is String && owner != userId)) return null;
    log(LogTopic.sync, 'Woken by the server: $kind changed elsewhere');
    return WakeMessage(kind);
  }

  Future<void> _pullWoken(String kind) async {
    if (!kinds.contains(kind)) return;
    await engine.sync(pushKinds: const {}, pullKinds: {kind});
  }

  /// After every (re)connect: what changed while the feed was down is not
  /// sent again, so everything this device syncs is pulled.
  Future<void> _catchUp() async {
    if (kinds.isEmpty) return;
    await engine.sync(pushKinds: const {}, pullKinds: kinds);
  }

  void _logLink() {
    final status = liveFeed.status.value;
    log(
      LogTopic.sync,
      'Live updates: ${status.state.name}'
      '${status.reason == null ? '' : ' (${status.reason})'}'
      '${status.retryIn == null ? '' : ', retrying in ${status.retryIn!.inSeconds} s'}',
      level: status.state == WakeLinkState.connected
          ? LogLevel.info
          : LogLevel.debug,
    );
  }

  void _logEvent(SyncEvent event) {
    switch (event) {
      case SyncStarted(:final phase):
        log(LogTopic.sync, 'Sync ${phase.name} started', level: LogLevel.debug);
      case SyncCompleted(:final stats, :final took):
        log(LogTopic.sync, 'Sync done in ${took.inMilliseconds} ms: $stats');
      case SyncErrorEvent(:final errorInfo, :final phase):
        log(
          LogTopic.sync,
          'Sync ${phase.name} failed: ${describeFailure(errorInfo).words}',
          level: LogLevel.warning,
        );
      case OperationFailedEvent(:final kind, :final errorInfo):
        log(
          LogTopic.sync,
          '$kind: ${describeFailure(errorInfo).words}',
          level: LogLevel.warning,
        );
      case ConflictDetectedEvent(:final conflict):
        log(LogTopic.sync, 'Conflict: ${conflict.kind}/${conflict.entityId}');
      default:
        log(LogTopic.sync, '$event', level: LogLevel.verbose);
    }
  }

  /// Stops the feed and the engine. The outbox stays as it is: what was
  /// queued goes out at this user's next sync.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    liveFeed.status.removeListener(_logLink);
    await liveFeed.dispose();
    // The subscription stops at once; what its future waits for is the
    // engine's stream cleaning up, and a broadcast stream has nothing to.
    unawaited(_engineEvents.cancel());
    engine.dispose();
  }
}
