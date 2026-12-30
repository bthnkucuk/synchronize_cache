import 'dart:async';

import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:sync_socket_wake_listener/src/wake_channel.dart';

/// Provides the socket.io server base URL.
typedef SocketUrlProvider = FutureOr<String> Function();

/// Provides the socket.io path (e.g. `/realtime.io`).
typedef SocketPathProvider = FutureOr<String> Function();

/// Provides the auth payload sent with the socket.io handshake: whatever the
/// server's connection middleware reads — a token, an app id.
///
/// Asked again on every connection attempt, socket.io's own reconnects
/// included, so a refreshed token is used from the next attempt on.
typedef SocketAuthProvider = FutureOr<Map<String, Object?>> Function();

/// Makes a socket.io client socket; the default is `io.io`. A seam for
/// tests.
typedef SocketIoFactory = io.Socket Function(
  String url,
  Map<String, dynamic> options,
);

/// A [WakeChannel] to a socket.io server that emits [event] with
/// `{"kind": "<kind>"}` — typically to a room per user, such as
/// `uid:{user_id}`, after the write is committed. An `id` and a `device` in
/// the payload (the record, the device that wrote it) go into the
/// [WakeMessage].
///
/// A wake the server sends with an acknowledgement is acknowledged on
/// arrival. A dropped transport is retried by socket.io, with its backoff
/// ([reconnectionDelay] to [reconnectionDelayMax]); a kick by the server
/// (`io server disconnect`), a refusal by its connection middleware and an
/// auth provider that throws end the connection, and the listener retries.
final class SocketIoWakeChannel implements WakeChannel {
  SocketIoWakeChannel({
    required this._urlProvider,
    required this._pathProvider,
    required this._authProvider,
    this.event = 'sync:wake',
    this.transports = const ['websocket'],
    this.reconnectionDelay = const Duration(seconds: 2),
    this.reconnectionDelayMax = const Duration(seconds: 20),
    this.randomizationFactor = 0.5,
    SocketIoFactory? socketFactory,
  }) : _socketFactory = socketFactory ?? io.io;

  final SocketUrlProvider _urlProvider;
  final SocketPathProvider _pathProvider;
  final SocketAuthProvider _authProvider;
  final SocketIoFactory _socketFactory;

  /// The event that carries a wake.
  final String event;

  /// Allowed socket.io transports (defaults to `['websocket']`).
  final List<String> transports;

  /// Initial socket.io reconnection delay.
  final Duration reconnectionDelay;

  /// Maximum socket.io reconnection delay.
  final Duration reconnectionDelayMax;

  /// Jitter of socket.io's reconnection delay, 0 to 1.
  final double randomizationFactor;

  final _events = StreamController<WakeChannelEvent>.broadcast();

  io.Socket? _socket;

  /// Bumped by [disconnect]: a setup that was waiting for a provider when it
  /// happened finds a different number and gives up instead of opening a
  /// socket nobody tracks.
  int _generation = 0;

  /// The generation a setup is under way for. Cleared before that setup
  /// reports anything, so a connect() in answer to its report is not taken
  /// for a second one.
  int? _opening;

  @override
  Stream<WakeChannelEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    if (_socket != null || _opening == _generation) return;
    final generation = _opening = _generation;
    await _open(generation);
  }

  @override
  Future<void> disconnect() {
    _generation++;
    _opening = null;
    final socket = _socket;
    _socket = null;
    socket?.dispose();
    return Future<void>.value();
  }

  /// Releases the event stream; the channel cannot be used afterwards.
  Future<void> dispose() async {
    await disconnect();
    await _events.close();
  }

  Future<void> _open(int generation) async {
    try {
      final String url;
      final String path;
      try {
        final urlResult = _urlProvider();
        url = urlResult is Future<String> ? await urlResult : urlResult;
        if (generation != _generation) return;
        final pathResult = _pathProvider();
        path = pathResult is Future<String> ? await pathResult : pathResult;
      } on Object catch (error, stackTrace) {
        if (generation != _generation) return;
        _opening = null;
        _emit(
          WakeChannelError(error, stackTrace, 'resolving the socket.io url'),
        );
        _emit(WakeChannelDisconnected('no server address: $error'));
        return;
      }
      if (generation != _generation) return;

      io.Socket? created;
      try {
        late final io.Socket socket;
        socket = _socketFactory(
          url,
          io.OptionBuilder()
              .setTransports(transports)
              .setPath(path)
              // A Manager of its own for every connection. socket.io keeps one
              // per host and gives a second socket for that host the first one's
              // options — its path and its auth callback, which may still hold
              // the previous user's token.
              .enableForceNew()
              .enableAutoConnect()
              .enableReconnection()
              .setReconnectionAttempts(double.infinity)
              .setReconnectionDelay(reconnectionDelay.inMilliseconds)
              .setReconnectionDelayMax(reconnectionDelayMax.inMilliseconds)
              .setRandomizationFactor(randomizationFactor)
              .setAuthFn((send) => unawaited(_authenticate(socket, send)))
              .build(),
        );
        created = socket;
        _socket = socket;
        _opening = null;
        socket
          ..onConnect((_) {
            if (_isCurrent(socket)) _emit(const WakeChannelConnected());
          })
          ..onDisconnect((reason) => _onDisconnect(socket, reason))
          ..onConnectError((error) => _onConnectError(socket, error))
          ..on(event, (data) => _onWake(socket, data));
      } on Object catch (error, stackTrace) {
        created?.dispose();
        if (identical(_socket, created)) _socket = null;
        if (_opening == generation) _opening = null;
        if (generation != _generation) return;
        _emit(
          WakeChannelError(
            error,
            stackTrace,
            'opening the socket.io connection',
          ),
        );
        _emit(WakeChannelDisconnected('$error'));
      }
    } finally {
      if (_opening == generation) _opening = null;
    }
  }

  /// Called by socket.io whenever the transport opens: sends the auth
  /// payload, or ends the connection when there is none to send.
  Future<void> _authenticate(
    io.Socket socket,
    void Function(Map<dynamic, dynamic> auth) send,
  ) async {
    final Map<String, Object?> auth;
    try {
      final result = _authProvider();
      auth = result is Future<Map<String, Object?>> ? await result : result;
    } on Object catch (error, stackTrace) {
      if (!_isCurrent(socket)) return;
      _emit(WakeChannelError(error, stackTrace, 'the socket.io auth provider'));
      // Without the connect packet the transport stays open and the
      // namespace never connects — and socket.io sees nothing to retry.
      _drop(socket, 'the auth provider failed: $error');
      return;
    }
    if (_isCurrent(socket)) send(auth);
  }

  void _onDisconnect(io.Socket socket, Object? reason) {
    if (!_isCurrent(socket)) return;
    if (socket.active) {
      // A dropped transport: socket.io reconnects by itself.
      _emit(WakeChannelDisconnected('$reason', retrying: true));
    } else {
      // Kicked (`io server disconnect`): socket.io does not reconnect after
      // that, by design.
      _drop(socket, '$reason');
    }
  }

  void _onConnectError(io.Socket socket, Object? error) {
    if (!_isCurrent(socket)) return;
    if (socket.active) {
      // The server cannot be reached: socket.io keeps trying.
      _emit(WakeChannelDisconnected('$error', retrying: true));
    } else {
      // The connection middleware said no; socket.io gives up on the
      // socket.
      final message = error is Map ? error['message'] : null;
      _drop(socket, '${message ?? error}', refused: true);
    }
  }

  void _onWake(io.Socket socket, Object? data) {
    if (!_isCurrent(socket)) return;
    var payload = data;
    // A wake sent with an acknowledgement (or with several arguments)
    // reaches the handler as a list: the payload first, the ack callback
    // last.
    if (data is List) {
      final ack = data.isEmpty ? null : data.last;
      // Delivered is all the server asks to hear.
      if (ack is Function) Function.apply(ack, const [null]);
      payload = data.isEmpty ? null : data.first;
    }
    final kind = payload is Map ? payload['kind'] : null;
    if (kind is! String || kind.isEmpty) {
      _emit(
        WakeChannelError(
          FormatException('$event without a kind', '$payload'),
          StackTrace.current,
          'reading $event',
        ),
      );
      return;
    }
    final id = payload is Map ? payload['id'] : null;
    final device = payload is Map ? payload['device'] : null;
    _emit(
      WakeReceived(
        WakeMessage(
          kind,
          id: id is String ? id : null,
          device: device is String ? device : null,
        ),
      ),
    );
  }

  /// Ends [socket] for good and says so; the listener decides about a retry.
  void _drop(io.Socket socket, String reason, {bool refused = false}) {
    if (!_isCurrent(socket)) return;
    _socket = null;
    socket.dispose();
    _emit(WakeChannelDisconnected(reason, refused: refused));
  }

  bool _isCurrent(io.Socket socket) => identical(_socket, socket);

  void _emit(WakeChannelEvent event) {
    if (!_events.isClosed) _events.add(event);
  }
}
