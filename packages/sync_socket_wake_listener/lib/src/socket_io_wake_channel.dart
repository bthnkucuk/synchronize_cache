import 'dart:async';

import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:sync_socket_wake_listener/src/internal/wake_channel_lifecycle.dart';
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

  final _lifecycle = WakeChannelLifecycle<io.Socket>();

  @override
  Stream<WakeChannelEvent> get events => _lifecycle.events;

  @override
  Future<void> connect() => _lifecycle.connect(_open);

  @override
  Future<void> disconnect() => _lifecycle.disconnect(_disposeSocket);

  /// Releases the event stream; the channel cannot be used afterwards.
  Future<void> dispose() => _lifecycle.dispose(_disposeSocket);

  static void _disposeSocket(io.Socket socket) => socket.dispose();

  Future<void> _open(int generation) async {
    final String url;
    final String path;
    try {
      url = await _urlProvider();
      if (_lifecycle.isStale(generation)) return;
      path = await _pathProvider();
    } on Object catch (error, stackTrace) {
      _lifecycle.failOpen(
        generation,
        error,
        stackTrace,
        context: 'resolving the socket.io url',
        reason: 'no server address: $error',
      );
      return;
    }
    if (_lifecycle.isStale(generation)) return;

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
      _lifecycle
        ..current = socket
        ..clearOpening(generation);
      socket
        ..onConnect((_) {
          if (_lifecycle.isCurrent(socket)) {
            _lifecycle.emit(const WakeChannelConnected());
          }
        })
        ..onDisconnect((reason) => _onDisconnect(socket, reason))
        ..onConnectError((error) => _onConnectError(socket, error))
        ..on(event, (data) => _onWake(socket, data));
    } on Object catch (error, stackTrace) {
      created?.dispose();
      if (identical(_lifecycle.current, created)) _lifecycle.current = null;
      _lifecycle.failOpen(
        generation,
        error,
        stackTrace,
        context: 'opening the socket.io connection',
      );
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
      auth = await _authProvider();
    } on Object catch (error, stackTrace) {
      if (!_lifecycle.isCurrent(socket)) return;
      _lifecycle.emit(
        WakeChannelError(error, stackTrace, 'the socket.io auth provider'),
      );
      // Without the connect packet the transport stays open and the
      // namespace never connects — and socket.io sees nothing to retry.
      _drop(socket, 'the auth provider failed: $error');
      return;
    }
    if (_lifecycle.isCurrent(socket)) send(auth);
  }

  void _onDisconnect(io.Socket socket, Object? reason) {
    if (!_lifecycle.isCurrent(socket)) return;
    if (socket.active) {
      // A dropped transport: socket.io reconnects by itself.
      _lifecycle.emit(WakeChannelDisconnected('$reason', retrying: true));
    } else {
      // Kicked (`io server disconnect`): socket.io does not reconnect after
      // that, by design.
      _drop(socket, '$reason');
    }
  }

  void _onConnectError(io.Socket socket, Object? error) {
    if (!_lifecycle.isCurrent(socket)) return;
    if (socket.active) {
      // The server cannot be reached: socket.io keeps trying.
      _lifecycle.emit(WakeChannelDisconnected('$error', retrying: true));
    } else {
      // The connection middleware said no; socket.io gives up on the socket.
      final message = error is Map ? error['message'] : null;
      _drop(socket, '${message ?? error}', refused: true);
    }
  }

  void _onWake(io.Socket socket, Object? data) {
    if (!_lifecycle.isCurrent(socket)) return;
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
      _lifecycle.emit(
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
    _lifecycle.emit(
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
    if (!_lifecycle.isCurrent(socket)) return;
    _lifecycle.current = null;
    socket.dispose();
    _lifecycle.emit(WakeChannelDisconnected(reason, refused: refused));
  }
}
