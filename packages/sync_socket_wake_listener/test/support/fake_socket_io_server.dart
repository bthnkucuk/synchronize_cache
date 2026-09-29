// A socket.io server small enough to read: Engine.IO v4 and Socket.IO v5
// over a WebSocket, on port 0 of the loopback interface. It speaks the part
// of the protocol the wake listener uses — the handshake, CONNECT with an
// auth payload, a refusal, a kick, an event with or without an ack — so the
// real `socket_io_client` can be driven end to end inside a test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Decides about a CONNECT: `null` accepts it, a string refuses it with that
/// message.
typedef ConnectDecision = String? Function(Map<String, Object?>? auth);

/// One transport connection, as the server saw it.
final class FakeSocketIoClient {
  FakeSocketIoClient._(this._socket, this.uri);

  final WebSocket _socket;

  /// The upgrade request's URI: its path and query.
  final Uri uri;

  /// The auth payload of the CONNECT, once it arrived.
  final auth = Completer<Map<String, Object?>?>();

  /// Ack ids the client sent back.
  final acks = <int>[];

  final _acked = StreamController<int>.broadcast();

  /// Completes when the client or the server closed the connection.
  Future<void> get done => _socket.done;

  /// Emits `sync:wake` for [kind], asking for an ack when [ackId] is given;
  /// [extra] goes into the payload beside the kind.
  void wake(
    String kind, {
    int? ackId,
    String event = 'sync:wake',
    Map<String, Object?> extra = const {},
  }) {
    final args = jsonEncode([
      event,
      {'kind': kind, ...extra},
    ]);
    _send('42${ackId ?? ''}$args');
  }

  /// Waits for the ack with [id].
  Future<void> acked(int id) => acks.contains(id)
      ? Future.value()
      : _acked.stream.firstWhere((a) => a == id);

  /// Disconnects the namespace from the server's side: `socket.disconnect()`.
  void kick() => _send('41');

  /// Closes the transport without a word, as a network drop would.
  Future<void> drop() => _socket.close();

  void _send(String frame) {
    if (_socket.readyState == WebSocket.open) _socket.add(frame);
  }

  Future<void> _close() async {
    await _socket.close();
    await _acked.close();
  }
}

final class FakeSocketIoServer {
  FakeSocketIoServer._(this._server, this._decide);

  /// Starts a server; [decide] answers each CONNECT (default: accept).
  static Future<FakeSocketIoServer> start({ConnectDecision? decide}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeSocketIoServer._(server, decide ?? (_) => null);
    server.listen(fake._onRequest);
    return fake;
  }

  final HttpServer _server;
  ConnectDecision _decide;

  /// Every transport connection so far, in order.
  final clients = <FakeSocketIoClient>[];

  /// Every accepted CONNECT so far, in order.
  final connected = <FakeSocketIoClient>[];

  final _connections = StreamController<FakeSocketIoClient>.broadcast();
  final _accepted = StreamController<FakeSocketIoClient>.broadcast();
  final _handshakes = StreamController<Map<String, Object?>?>.broadcast();

  /// `http://127.0.0.1:<port>` — no path, the form that used to share a
  /// socket.io Manager between two listeners.
  String get url => 'http://127.0.0.1:${_server.port}';

  /// A new transport connection.
  Stream<FakeSocketIoClient> get connections => _connections.stream;

  /// A CONNECT the server accepted.
  Stream<FakeSocketIoClient> get accepted => _accepted.stream;

  /// Every CONNECT's auth payload, accepted or not.
  Stream<Map<String, Object?>?> get handshakes => _handshakes.stream;

  /// Changes how the next CONNECTs are answered.
  set decide(ConnectDecision decide) => _decide = decide;

  /// Waits until [count] CONNECTs were accepted in total.
  Future<FakeSocketIoClient> acceptedNumber(int count) async {
    while (connected.length < count) {
      await _accepted.stream.first;
    }
    return connected[count - 1];
  }

  Future<void> close() async {
    for (final client in clients) {
      await client._close();
    }
    await _server.close(force: true);
    await _connections.close();
    await _accepted.close();
    await _handshakes.close();
  }

  Future<void> _onRequest(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    // Closed by close(), through the client it is handed to.
    // ignore: close_sinks
    final socket = await WebSocketTransformer.upgrade(request);
    final client = FakeSocketIoClient._(socket, request.uri);
    clients.add(client);
    _connections.add(client);
    // Engine.IO open. The pings are far apart: no test lives long enough to
    // need one, and the client's ping timeout is their sum.
    final open = jsonEncode({
      'sid': 'engine-${clients.length}',
      'upgrades': <String>[],
      'pingInterval': 600000,
      'pingTimeout': 600000,
      'maxPayload': 1000000,
    });
    socket
      ..add('0$open')
      ..listen(
        (frame) => _onFrame(client, frame as String),
        onError: (Object _) {},
      );
  }

  void _onFrame(FakeSocketIoClient client, String frame) {
    // Engine.IO message (4) carrying a Socket.IO packet.
    if (!frame.startsWith('4') || frame.length < 2) return;
    final packet = frame.substring(1);
    switch (packet[0]) {
      case '0': // CONNECT, to the main namespace, with the auth payload.
        final body = packet.substring(1);
        final auth = body.isEmpty
            ? null
            : (jsonDecode(body) as Map).cast<String, Object?>();
        if (!client.auth.isCompleted) client.auth.complete(auth);
        _handshakes.add(auth);
        final refusal = _decide(auth);
        if (refusal == null) {
          client._send('40${jsonEncode({'sid': 'socket-${clients.length}'})}');
          connected.add(client);
          _accepted.add(client);
        } else {
          client._send('44${jsonEncode({'message': refusal})}');
        }
      case '3': // ACK: `3<id>[…]`.
        final id = int.parse(RegExp(r'^3(\d+)').firstMatch(packet)!.group(1)!);
        client.acks.add(id);
        client._acked.add(id);
    }
  }
}
