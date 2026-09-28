import 'dart:async';
import 'dart:convert';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter/foundation.dart' show ValueListenable, immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// How the app is doing on the backend's live change feed.
enum LiveUpdatesState {
  /// Switched off.
  off,

  /// Opening the socket.
  connecting,

  /// Connected: a change on the server reaches this device in about a
  /// second.
  connected,

  /// The socket dropped, or the server refused it; a retry is scheduled.
  reconnecting,
}

/// Where the live feed stands, for the sync panel.
@immutable
final class LiveUpdatesStatus {
  const new({
    this.enabled = false,
    this.state = LiveUpdatesState.off,
    this.clients,
  });

  /// Whether the user wants live updates at all.
  final bool enabled;

  final LiveUpdatesState state;

  /// How many apps of this user the server said were listening, this one
  /// included — from its `hello` frame.
  final int? clients;

  /// A sentence for the sync panel.
  String get description => switch (state) {
    LiveUpdatesState.off =>
      'Live updates: off — other devices reach you at the next sync',
    LiveUpdatesState.connecting => 'Live updates: on — connecting…',
    LiveUpdatesState.connected =>
      'Live updates: on — connected'
          '${clients == null || clients! < 2 ? '' : ', $clients apps online'}',
    LiveUpdatesState.reconnecting => 'Live updates: on — reconnecting…',
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveUpdatesStatus &&
          other.enabled == enabled &&
          other.state == state &&
          other.clients == clients;

  @override
  int get hashCode => Object.hash(enabled, state, clients);

  @override
  String toString() => 'LiveUpdatesStatus(${state.name}, clients: $clients)';
}

/// Follows the backend's `GET /ws` feed, and pulls when it says so — one
/// connection per session.
///
/// Sync is a pull: without this, a change made on device A reaches device B
/// at B's next sync. The feed carries no data, only "kind X moved on", and
/// the answer is the normal pull, so nothing about paging, tombstones or
/// conflicts is duplicated here.
///
/// The connection is `sync_socket_wake_listener`'s, the one any app of the
/// library would use: a [WebSocketWakeChannel] reads the frames and a
/// [SocketWakeListener] decides what they cause — a burst becomes one pull
/// per kind, frames that arrive while a pull runs cause one more, every
/// (re)connect catches up (a frame sent while the app was not listening is
/// not sent again), the backend being down is met with backoff, and the
/// socket closes while the app is not on screen. What is left here is this
/// feed's own: reading its frames, the count of apps online, and the lines
/// for the sync log.
///
/// The feed is signed in: the handshake carries the user's token
/// ([WebSocketWakeChannel]'s `authProvider` — in the address, `?token=`,
/// since a browser's WebSocket carries no headers), and the backend puts
/// the app in its user's room. Its `hello` counts that user's apps, and its
/// frames are that user's changes; a frame that names somebody else is
/// dropped all the same. A token the backend does not know is refused
/// (close code 4401): the listener tries again with backoff, asking for the
/// token each time — renewed meanwhile by the sync's next request.
final class LiveUpdates extends CubitSignal<LiveUpdatesStatus> {
  /// [onChanged] pulls a kind the server said changed — and, after a
  /// (re)connect, every one of [kinds]. [token] signs the socket in: the
  /// user's token, or `null` while there is none. [connect] opens the
  /// socket — through the device's network switch, in the app; a fake, in
  /// tests.
  new({
    required Uri backendUrl,
    required this.kinds,
    required this._onChanged,
    required this._log,
    this.userId,
    Future<String?> Function()? token,
    WebSocketChannel Function(Uri url)? connect,
    this.debounce = const Duration(milliseconds: 300),
  }) : _connect = connect ?? openLiveFeedSocket,
       super(
         initialState: const LiveUpdatesStatus(),
         options: const SignalOptions(name: 'LiveUpdates'),
       ) {
    _channel = WebSocketWakeChannel(
      url: feedUrl(backendUrl),
      parse: _readChange,
      // Asked before every handshake: a token renewed meanwhile is the one
      // the next one carries.
      authProvider: token == null
          ? null
          : () async => switch (await token()) {
              final token? when token.isNotEmpty => WebSocketAuth(
                query: {'token': token},
                headers: {'Authorization': 'Bearer $token'},
              ),
              _ => WebSocketAuth.none,
            },
      connector: (url, _) => _socket = _connect(url),
    );
    _listener = SocketWakeListener<GeneratedDatabase>.channel(
      channel: _channel,
      onWake: (kind) => _oneAtATime(kind, () => _pull(kind)),
      catchUp: _catchUp,
      debounce: debounce,
      reconnectionDelay: const Duration(seconds: 1),
      reconnectionDelayMax: const Duration(seconds: 30),
      logger: (message) => log(LogTopic.sync, message, level: LogLevel.debug),
      onError: (error, _, [_]) =>
          _log.add('Live updates: $error', level: SyncLogLevel.warning),
    );
  }

  /// `http://host` → `ws://host/ws`, `https` → `wss`.
  static Uri feedUrl(Uri backendUrl) => backendUrl.replace(
    scheme: backendUrl.scheme == 'https' ? 'wss' : 'ws',
    path: '/ws',
  );

  /// The signed-in user. A `changed` frame that names somebody else is
  /// dropped — the backend sends none, and their records are not in this
  /// user's pull anyway. `null` follows every frame.
  final String? userId;

  /// What a (re)connect pulls: everything may have changed meanwhile.
  final Set<String> kinds;

  /// How long several `changed` frames are collected before one pull runs.
  /// The server cannot tell whose write it was, so this device is woken by
  /// its own pushes too: a burst of five writes must not cause five pulls.
  final Duration debounce;

  final Future<void> Function(String kind) _onChanged;
  final SyncLog _log;
  final WebSocketChannel Function(Uri url) _connect;

  late final WebSocketWakeChannel _channel;
  late final SocketWakeListener<GeneratedDatabase> _listener;

  /// The socket opened last.
  WebSocketChannel? _socket;
  StreamSubscription<Object?>? _frames;

  /// The pulls this feed set off, one after the other for each kind — and
  /// each kind on its own: a pull that waits (for a todo's conflict to be
  /// answered) holds up the pulls of its kind, never another kind's.
  final Map<String, Future<void>> _pulls = {};

  /// How the connection stands — the app bar's status reads it.
  ValueListenable<WakeLinkStatus> get link => _listener.status;

  bool get enabled => value.enabled;

  /// Switches the feed on or off.
  Future<void> setEnabled({required bool enabled}) async {
    if (this.enabled == enabled || isClosed) return;
    if (enabled) {
      _emitStatus(value.copyWith(enabled: true));
      _frames = _channel.messages.listen(_readGreeting);
      _listener.status.addListener(_linkChanged);
      await _listener.start();
    } else {
      await _stop();
      _emitStatus(const LiveUpdatesStatus());
      _log.add('Live updates switched off');
    }
  }

  /// Closes the socket that is open — what losing the network does. The
  /// listener notices and retries with backoff.
  void dropConnection() {
    final socket = _socket;
    _socket = null;
    unawaited(socket?.sink.close());
  }

  Future<void> _stop() async {
    _listener.status.removeListener(_linkChanged);
    await _listener.dispose();
    unawaited(_frames?.cancel());
    _frames = null;
  }

  /// `hello` says how many apps are listening, this one included.
  void _readGreeting(Object? message) {
    final frame = _decode(message);
    if (frame == null || frame['type'] != 'hello') return;
    final clients = frame['clients'];
    final count = clients is int ? clients : null;
    _log.add('Live updates connected (${count ?? 1} app(s) online)');
    _emitStatus(value.copyWith(clients: count));
  }

  /// `changed` wakes its kind — unless it is another user's record.
  WakeMessage? _readChange(Object? message) {
    final frame = _decode(message);
    if (frame == null || frame['type'] != 'changed') return null;
    final kind = frame['kind'];
    if (kind is! String || kind.isEmpty) return null;
    // A frame that names nobody comes from a server without users, and is
    // everybody's business.
    final owner = frame['userId'];
    if (userId != null && owner is String && owner != userId) return null;
    _log.add('Woken by the server: $kind changed elsewhere', verbose: true);
    return WakeMessage(kind);
  }

  static Map<String, Object?>? _decode(Object? message) {
    if (message is! String) return null;
    try {
      final json = jsonDecode(message);
      return json is Map<String, Object?> ? json : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _oneAtATime(String kind, Future<void> Function() pull) =>
      _pulls[kind] = (_pulls[kind] ?? Future.value()).then((_) => pull());

  Future<void> _pull(String kind) async {
    try {
      await _onChanged(kind);
    } on Object catch (error) {
      _log.add(
        'Pull after a server wake failed: $error',
        level: SyncLogLevel.warning,
      );
    }
  }

  /// After a (re)connect: a pull of every kind, each in its kind's turn.
  ///
  /// Not waited for: the listener holds every wake while a catch-up runs,
  /// and a kind whose pull waits for the user would hold the others' live
  /// updates with it. A wake that comes meanwhile is pulled after its
  /// kind's catch-up, so nothing is pulled before a change and then missed.
  Future<void> _catchUp() async {
    for (final kind in kinds) {
      unawaited(
        _oneAtATime(kind, () async {
          try {
            await _onChanged(kind);
          } on Object catch (error) {
            _log.add(
              'Catching up after a reconnect failed: $error',
              level: SyncLogLevel.warning,
            );
          }
        }),
      );
    }
  }

  void _linkChanged() {
    final status = _listener.status.value;
    final retryIn = status.retryIn;
    if (retryIn != null) {
      _log.add(
        'Live updates lost (${status.reason}); retrying in '
        '${retryIn.inSeconds}s',
        level: SyncLogLevel.warning,
      );
    }
    _emitStatus(
      value.copyWith(
        state: switch (status.state) {
          WakeLinkState.off => LiveUpdatesState.off,
          WakeLinkState.connecting => LiveUpdatesState.connecting,
          WakeLinkState.connected => LiveUpdatesState.connected,
          // Refused — a token the backend does not know any more: the
          // listener tries again, with the token as it is then.
          WakeLinkState.reconnecting ||
          WakeLinkState.unauthorized => LiveUpdatesState.reconnecting,
        },
      ),
    );
  }

  void _emitStatus(LiveUpdatesStatus status) {
    if (!isClosed) emit(status);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    await _stop();
    // Released once the listener let go of it; nothing waits for its
    // streams to wind down.
    unawaited(_channel.dispose());
    await super.close();
  }
}

extension on LiveUpdatesStatus {
  LiveUpdatesStatus copyWith({
    bool? enabled,
    LiveUpdatesState? state,
    int? clients,
  }) => LiveUpdatesStatus(
    enabled: enabled ?? this.enabled,
    state: state ?? this.state,
    clients: clients ?? this.clients,
  );
}
