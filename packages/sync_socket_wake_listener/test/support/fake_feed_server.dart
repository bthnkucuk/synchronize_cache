// A plain WebSocket feed on port 0 of the loopback interface, shaped like
// the example backend's `GET /ws`: a `hello` frame with the number of
// connected apps, then `changed` frames — JSON text, no socket.io.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One connected app, as the feed saw it.
final class FakeFeedClient {
  FakeFeedClient._(this._socket, this.uri, this.headers);

  final WebSocket _socket;

  /// The upgrade request's URI, with the query the client signed in with.
  final Uri uri;

  /// The upgrade request's headers.
  final HttpHeaders headers;

  /// Completes when the connection is closed.
  Future<void> get done => _socket.done;

  /// Sends one frame; a map is sent as JSON text.
  void send(Object frame) =>
      _socket.add(frame is String ? frame : jsonEncode(frame));

  /// Closes the connection from the server's side.
  Future<void> close([int? code, String? reason]) =>
      _socket.close(code, reason);
}

final class FakeFeedServer {
  FakeFeedServer._(this._server);

  static Future<FakeFeedServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeFeedServer._(server);
    server.listen(fake._onRequest);
    return fake;
  }

  final HttpServer _server;

  /// Every connection so far, in order.
  final clients = <FakeFeedClient>[];

  final _connections = StreamController<FakeFeedClient>.broadcast();

  /// Answers the next upgrade requests with this HTTP status instead of
  /// upgrading them, while it is set.
  int? refuseWith;

  /// Whether a new connection is greeted with a `hello` frame.
  bool greet = true;

  /// `ws://127.0.0.1:<port>/ws`.
  Uri get url => Uri.parse('ws://127.0.0.1:${_server.port}/ws');

  /// A new connection.
  Stream<FakeFeedClient> get connections => _connections.stream;

  /// Waits until [count] connections were made in total.
  Future<FakeFeedClient> connectionNumber(int count) async {
    while (clients.length < count) {
      await _connections.stream.first;
    }
    return clients[count - 1];
  }

  /// Sends [frame] to every connected app.
  void broadcast(Object frame) {
    for (final client in clients) {
      if (client._socket.readyState == WebSocket.open) client.send(frame);
    }
  }

  Future<void> close() async {
    for (final client in clients) {
      await client._socket.close();
    }
    await _server.close(force: true);
    await _connections.close();
  }

  Future<void> _onRequest(HttpRequest request) async {
    final refusal = refuseWith;
    if (refusal != null || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = refusal ?? HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final headers = request.headers;
    // Closed by close(), through the client it is handed to.
    // ignore: close_sinks
    final socket = await WebSocketTransformer.upgrade(request);
    final client = FakeFeedClient._(socket, request.uri, headers);
    clients.add(client);
    // The backend listens too, or it would never notice the close.
    socket.listen((_) {}, onError: (Object _) {});
    if (greet) {
      final online = clients.where((c) => c._socket.closeCode == null).length;
      client.send({'type': 'hello', 'clients': online});
    }
    _connections.add(client);
  }
}
