import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/status.dart' as status;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Who a CONNECT signs in as: the user of [token] — the auth payload's
/// `token`, else the upgrade request's — or `null` to refuse it.
typedef SocketIoSignIn = String? Function(String? token);

/// An Engine.IO error, answered instead of an upgrade: the [code] and the
/// [message] Engine.IO servers answer with.
typedef EngineIoError = ({int code, String message});

/// The live change feed in socket.io's shape — `GET /socket_io/` — beside
/// `/ws`'s plain WebSocket (`ChangeHub`): the same changes, one room per
/// user, signed in with the same token. For an app that listens through a
/// socket.io client, as the wake listener's `SocketIoWakeChannel` does.
///
/// A socket.io server small enough to read: Engine.IO v4 and Socket.IO v5 —
/// the protocol of socket.io 3 and 4 servers — over the WebSocket transport
/// alone (no long-polling: a client sets `transports: ['websocket']`), the
/// namespace `/` alone, text packets alone. What it speaks:
///
/// - Engine.IO's handshake, `0{"sid", "upgrades": [], "pingInterval",
///   "pingTimeout", "maxPayload"}`, and its heartbeat: the server pings (`2`)
///   every [pingInterval], the app answers (`3`), and one that has not
///   answered within [pingTimeout] is closed — as is a transport that
///   connects no namespace within [connectTimeout];
/// - the CONNECT of `/` with the auth payload a socket.io client sends,
///   `40{"token": "…"}`: accepted with the socket's id, `40{"sid": "…"}`,
///   and the app joins its user's room; refused with `44{"message": "…"}`
///   ([refusal]), which the client reads as `connect_error` — a token the
///   server does not know, or an armed `/simulate/refuse_feed`
///   ([SocketIoSignIn]);
/// - `42["sync:wake", {"kind", "userId", "id", "at", "device"}]` to a user's
///   apps after every write of theirs ([recordChanged]): the fields of
///   `/ws`'s `changed` frame, under the wake listener's own event;
/// - a DISCONNECT (`41`), or a closed transport, leaves the room.
///
/// Like `/ws`, a hint and never data: the app answers with its pull. And
/// like the hub, free of the server's plumbing: the route upgrades the
/// request and hands the socket over ([accept]).
final class SocketIoFeed {
  new({
    this.pingInterval = const Duration(seconds: 25),
    this.pingTimeout = const Duration(seconds: 20),
    this.connectTimeout = const Duration(seconds: 45),
  });

  /// The event a change goes out as: the wake listener's
  /// (`SocketIoWakeChannel.event`).
  static const wakeEvent = 'sync:wake';

  /// The largest packet a client may send, as the handshake says.
  static const maxPayload = 1000000;

  /// What a refused CONNECT is told — an unknown token, an armed refusal.
  static const refusal =
      'Sign in first: connect with the auth payload {"token": "<token from '
      'POST /auth/login>"}';

  /// How often the server pings an app.
  final Duration pingInterval;

  /// How long an app has to answer a ping.
  final Duration pingTimeout;

  /// How long a transport may stay open without connecting a namespace.
  final Duration connectTimeout;

  /// The connected apps, by user, each under its number.
  final Map<String, Map<int, _Transport>> _rooms = {};

  /// Every transport that is open, connected to a namespace or not.
  final Set<_Transport> _open = {};
  int _nextNumber = 0;

  /// How many apps are connected, over every user.
  int get clientCount =>
      _rooms.values.fold(0, (count, room) => count + room.length);

  /// How many apps of [userId] are connected.
  int clientCountOf(String userId) => _rooms[userId]?.length ?? 0;

  /// Why a request to the feed is not upgraded — Engine.IO's error, which
  /// the route answers with a `400` — or `null` when it is: Engine.IO 4
  /// (`EIO=4`), the websocket transport, and no session to carry on
  /// (`sid`: a long-polling session's upgrade, and there are none here).
  static EngineIoError? checkHandshake(Map<String, String> query) {
    if (query['EIO'] != '4') {
      return (code: 5, message: 'Unsupported protocol version');
    }
    if (query['transport'] != 'websocket') {
      return (code: 0, message: 'Transport unknown');
    }
    if (query.containsKey('sid')) {
      return (code: 1, message: 'Session ID unknown');
    }
    return null;
  }

  /// Takes over [channel], a WebSocket upgraded for the feed: Engine.IO's
  /// handshake at once, then what the app sends. [handshakeToken] — the
  /// upgrade request's `?token=` or `Authorization: Bearer` — signs in a
  /// CONNECT whose auth payload has no token.
  void accept(
    WebSocketChannel channel, {
    required SocketIoSignIn signIn,
    String? handshakeToken,
  }) {
    final transport = _Transport(
      this,
      channel,
      signIn: signIn,
      handshakeToken: handshakeToken,
    );
    _open.add(transport);
    transport.start();
  }

  /// Tells the apps of [userId] that one of their records changed. The hub
  /// tells this feed of every change it announces (`ChangeHub(alsoTell:)`),
  /// so every write the server applies is said on both feeds.
  void recordChanged({
    required String kind,
    required String id,
    required String userId,
    required DateTime at,
    String? device,
  }) {
    final room = _rooms[userId];
    if (room == null) return;
    final packet = _event(wakeEvent, {
      'kind': kind,
      'userId': userId,
      'id': id,
      'at': at.toUtc().toIso8601String(),
      'device': ?device,
    });
    // A transport that cannot be written to any more closes itself and
    // leaves the room: the others are still told.
    for (final transport in room.values.toList()) {
      transport.send(packet);
    }
  }

  /// Closes every transport — for a server that stops, a test's.
  Future<void> close() async {
    for (final transport in _open.toList()) {
      transport.close();
    }
  }

  /// `42["name", data]`: an event to the namespace `/`.
  static String _event(String name, Object? data) =>
      '42${jsonEncode([name, data])}';

  int _join(String userId, _Transport transport) {
    final number = _nextNumber++;
    (_rooms[userId] ??= {})[number] = transport;
    return number;
  }

  void _leave(String userId, int number) {
    final room = _rooms[userId];
    if (room == null) return;
    room.remove(number);
    if (room.isEmpty) _rooms.remove(userId);
  }
}

/// One app's WebSocket, as the feed speaks on it.
final class _Transport {
  new(this._feed, this._channel, {required this._signIn, this._handshakeToken});

  final SocketIoFeed _feed;
  final WebSocketChannel _channel;
  final SocketIoSignIn _signIn;
  final String? _handshakeToken;
  static const _ids = Uuid();

  StreamSubscription<Object?>? _frames;
  Timer? _pinging;
  Timer? _pongDue;
  Timer? _unconnected;
  bool _closed = false;

  /// Whose room the app is in, and under which number — `null` until a
  /// CONNECT is accepted.
  ({String user, int number})? _member;

  /// Engine.IO's handshake, and the timers of the heartbeat and of the
  /// CONNECT.
  void start() {
    _frames = _channel.stream.listen(
      _onFrame,
      onDone: _stop,
      onError: (Object _) => _stop(),
      cancelOnError: true,
    );
    send(
      '0${jsonEncode({'sid': _ids.v4(), 'upgrades': const <String>[], 'pingInterval': _feed.pingInterval.inMilliseconds, 'pingTimeout': _feed.pingTimeout.inMilliseconds, 'maxPayload': SocketIoFeed.maxPayload})}',
    );
    _pinging = Timer.periodic(_feed.pingInterval, (_) => _ping());
    _unconnected = Timer(_feed.connectTimeout, close);
  }

  /// A ping; an app that does not answer it in time is gone.
  void _ping() {
    send('2');
    _pongDue ??= Timer(_feed.pingTimeout, close);
  }

  void _onFrame(Object? frame) {
    // Binary frames carry binary packets, which the feed does not speak.
    if (frame is! String || frame.isEmpty) return;
    switch (frame[0]) {
      // The answer to a ping.
      case '3':
        _pongDue?.cancel();
        _pongDue = null;
      // A ping of the app's own — Engine.IO 3's direction — answered.
      case '2':
        send('3${frame.substring(1)}');
      // The app closes the transport.
      case '1':
        close();
      // A Socket.IO packet.
      case '4':
        _onPacket(frame.substring(1));
    }
  }

  /// `<type>[<namespace>,][<data>]`; the namespace `/` is left out.
  void _onPacket(String packet) {
    if (packet.isEmpty) return;
    var rest = packet.substring(1);
    var namespace = '/';
    if (rest.startsWith('/')) {
      final comma = rest.indexOf(',');
      namespace = comma < 0 ? rest : rest.substring(0, comma);
      rest = comma < 0 ? '' : rest.substring(comma + 1);
    }
    switch (packet[0]) {
      case '0':
        _connect(namespace, rest);
      case '1' when namespace == '/':
        _leave();
      // An event, an ack: the feed tells, it listens to nothing.
    }
  }

  /// A CONNECT: signed in, the app joins its user's room; otherwise it is
  /// refused, and may try again on the same transport.
  void _connect(String namespace, String data) {
    if (namespace != '/') {
      send('44$namespace,${jsonEncode({'message': 'Invalid namespace'})}');
      return;
    }
    final token = switch (_objectOf(data)?['token']) {
      final String token when token.isNotEmpty => token,
      _ => _handshakeToken,
    };
    final user = _signIn(token);
    if (user == null) {
      send('44${jsonEncode({'message': SocketIoFeed.refusal})}');
      return;
    }
    // A second CONNECT of `/` on the same transport starts over.
    _leave();
    _unconnected?.cancel();
    _unconnected = null;
    _member = (user: user, number: _feed._join(user, this));
    send('40${jsonEncode({'sid': _ids.v4()})}');
  }

  void _leave() {
    final member = _member;
    if (member == null) return;
    _member = null;
    _feed._leave(member.user, member.number);
  }

  /// Sends [frame]; a transport that cannot take it any more is closed.
  void send(String frame) {
    if (_closed) return;
    try {
      _channel.sink.add(frame);
    } on Object {
      close();
    }
  }

  /// Closes the transport from the server's side.
  void close() {
    if (_closed) return;
    _stop();
    unawaited(_frames?.cancel());
    unawaited(
      _channel.sink.close(status.normalClosure).catchError((Object _) {}),
    );
  }

  /// Done: no timer runs, the app is in no room.
  void _stop() {
    _closed = true;
    _pinging?.cancel();
    _pongDue?.cancel();
    _unconnected?.cancel();
    _leave();
    _feed._open.remove(this);
  }

  static Map<String, Object?>? _objectOf(String data) {
    if (data.isEmpty) return null;
    try {
      final json = jsonDecode(data);
      return json is Map ? json.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }
}
