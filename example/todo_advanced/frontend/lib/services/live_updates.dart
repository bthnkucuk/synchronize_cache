import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter/foundation.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// How the app is doing on the backend's live change feed.
enum LiveUpdatesState {
  /// The user switched live updates off.
  off,

  /// Trying to open the socket.
  connecting,

  /// Connected; a change on the server reaches this device in about a second.
  connected,

  /// The socket dropped and a retry is scheduled.
  reconnecting,
}

/// Opens a channel to `url`. Injected so tests can hand in a fake.
typedef ChannelFactory = WebSocketChannel Function(Uri url);

/// Follows the backend's `GET /ws` feed and pulls when it says so.
///
/// Sync is a pull model: without this, a change made on device A reaches
/// device B at B's next timer tick — up to five minutes later. The feed
/// carries no data, only "kind X moved on"; the app answers with its normal
/// pull, so nothing about paging, tombstones or conflicts has to be
/// duplicated here.
///
/// The connection is `sync_socket_wake_listener`'s, the same one any app of
/// this library would use: a [WebSocketWakeChannel] reads the frames, a
/// [SocketWakeListener] decides what they cause. It collects a burst of
/// frames into one pull per kind, pulls once more for frames that arrive
/// while that pull runs, catches up with [onReconnected] after every
/// (re)connect — a frame sent while this app was not listening is not sent
/// again — backs off while the backend is down, and closes the socket while
/// the app is not on screen. What is left here is this feed's own: reading
/// its frames, the count of apps online, and the lines for the sync log.
///
/// Turning it off is a feature, not a fallback: with live updates off the
/// difference between "arrives instantly" and "arrives at the next sync"
/// becomes something you can watch.
///
/// The feed is not signed in, so it carries every user's changes; a frame
/// names the user whose record changed, and [userId]'s app pulls only for
/// its own.
class LiveUpdates extends ChangeNotifier {
  LiveUpdates({
    required Uri backendUrl,
    required this.onChanged,
    required this.log,
    this.userId,
    this.onReconnected,
    ChannelFactory? connect,
    this.debounce = const Duration(milliseconds: 300),
  }) {
    _channel = WebSocketWakeChannel(
      url: _feedUrl(backendUrl),
      parse: _readChange,
      connector: connect == null ? null : (url, _) => connect(url),
      // Where the app runs on dart:io: a connection that died without a
      // close — a laptop that slept — is noticed within a minute. A browser
      // keeps its connection alive by itself.
      pingInterval: const Duration(seconds: 30),
    );
    _listener = SocketWakeListener<GeneratedDatabase>.channel(
      channel: _channel,
      onWake: (kind) => _oneAtATime(() => _pull(kind)),
      catchUp: () => _oneAtATime(_catchUp),
      debounce: debounce,
      reconnectionDelay: _minRetry,
      reconnectionDelayMax: _maxRetry,
      onError: (error, _, [_]) => log('Live updates: $error'),
    );
  }

  /// The signed-in user. A `changed` frame that names somebody else is
  /// dropped: their records are not in this user's pull, so waking up for
  /// them would only cost a request. `null` follows every frame.
  final String? userId;

  /// Runs a pull of one kind after the server said it changed.
  final Future<void> Function(String kind) onChanged;

  /// Runs a pull of everything after the feed (re)connected; `null` pulls
  /// nothing then.
  final Future<void> Function()? onReconnected;

  /// Writes a line into the app's sync log.
  final void Function(String message) log;

  /// How long several `changed` frames are collected before one pull runs.
  ///
  /// The server cannot tell whose write it was, so this device is woken by
  /// its own pushes too; a burst of five writes must not cause five pulls.
  final Duration debounce;

  /// Backoff bounds for reconnects.
  static const _minRetry = Duration(seconds: 1);
  static const _maxRetry = Duration(seconds: 30);

  late final WebSocketWakeChannel _channel;
  late final SocketWakeListener<GeneratedDatabase> _listener;
  StreamSubscription<Object?>? _frames;

  LiveUpdatesState _state = LiveUpdatesState.off;
  LiveUpdatesState get state => _state;

  /// How many apps the server said were listening, from the `hello` frame.
  int? _clients;
  int? get connectedClients => _clients;

  /// Whether the user wants live updates at all.
  bool get enabled => _enabled;
  bool _enabled = false;

  bool _disposed = false;

  /// The pulls this feed set off, one after the other: the sync panel runs
  /// one sync at a time, and the kinds of one burst are pulled in turn.
  Future<void> _pulls = Future.value();

  /// A sentence for the sync panel.
  String get description => switch (_state) {
    LiveUpdatesState.off =>
      'Live updates: off — other devices reach you at the next sync',
    LiveUpdatesState.connecting => 'Live updates: on — connecting…',
    LiveUpdatesState.connected =>
      'Live updates: on — connected'
          '${_clients == null || _clients! < 2 ? '' : ', $_clients apps online'}',
    LiveUpdatesState.reconnecting => 'Live updates: on — reconnecting…',
  };

  /// Switches the feed on or off.
  Future<void> setEnabled({required bool value}) async {
    if (_enabled == value || _disposed) return;
    _enabled = value;
    if (value) {
      _frames = _channel.messages.listen(_readGreeting);
      _listener.status.addListener(_statusChanged);
      await _listener.start();
    } else {
      await _stop();
      _setState(LiveUpdatesState.off);
      log('Live updates switched off');
    }
  }

  Future<void> _stop() async {
    _listener.status.removeListener(_statusChanged);
    await _listener.dispose();
    await _frames?.cancel();
    _frames = null;
    _clients = null;
  }

  /// `hello` says how many apps are listening, this one included.
  void _readGreeting(Object? message) {
    final frame = _decode(message);
    if (frame == null || frame['type'] != 'hello') return;
    final clients = frame['clients'];
    _clients = clients is int ? clients : null;
    log('Live updates connected (${_clients ?? 1} app(s) online)');
    notifyListeners();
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
    log('Woken by server: $kind changed elsewhere');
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

  Future<void> _oneAtATime(Future<void> Function() pull) =>
      _pulls = _pulls.then((_) => pull());

  Future<void> _pull(String kind) async {
    try {
      await onChanged(kind);
    } on Object catch (error) {
      log('Pull after a server wake failed: $error');
    }
  }

  Future<void> _catchUp() async {
    try {
      await onReconnected?.call();
    } on Object catch (error) {
      log('Catching up after a reconnect failed: $error');
    }
  }

  void _statusChanged() {
    final status = _listener.status.value;
    final retryIn = status.retryIn;
    if (retryIn != null) {
      log(
        'Live updates lost (${status.reason}); retrying in '
        '${retryIn.inSeconds}s',
      );
    }
    _setState(switch (status.state) {
      WakeLinkState.off => LiveUpdatesState.off,
      WakeLinkState.connecting => LiveUpdatesState.connecting,
      WakeLinkState.connected => LiveUpdatesState.connected,
      // The feed signs nobody in; a refusal is one more reason it is down.
      WakeLinkState.reconnecting ||
      WakeLinkState.unauthorized => LiveUpdatesState.reconnecting,
    });
  }

  void _setState(LiveUpdatesState state) {
    if (_state == state) return;
    _state = state;
    if (!_disposed) notifyListeners();
  }

  /// `http://host/` → `ws://host/ws` (and `https` → `wss`).
  static Uri _feedUrl(Uri backendUrl) => backendUrl.replace(
    scheme: backendUrl.scheme == 'https' ? 'wss' : 'ws',
    path: '/ws',
  );

  @override
  void dispose() {
    _disposed = true;
    _enabled = false;
    unawaited(_stop().then((_) => _channel.dispose()));
    super.dispose();
  }
}
