import 'dart:async';
import 'dart:io';

import 'package:demo_backend/services/socket_io_feed.dart';
import 'package:flutter_test/flutter_test.dart' show setUpAll, tearDownAll;
import 'package:web_socket_channel/io.dart';

import 'fake_backend.dart';

/// The demo backend's live feed in socket.io's shape — its own
/// `SocketIoFeed`, which `example/backend` serves on `/socket_io/` — on a
/// port of the test's, over the backend in memory ([FakeBackend]): a CONNECT
/// is signed in with its tokens and refused as its `/simulate/refuse_feed`
/// says, and every record it stores is said as `sync:wake`.
///
/// A test points the app's backend at [url]: the socket.io client connects
/// here, and the requests still go to the backend in memory, which answers
/// them whatever their host. A socket on dart:io needs the real
/// `HttpClient`: a test that uses one takes away the test binding's
/// ([realHttp]).
final class SocketIoTestServer {
  new _(this._server, this.feed);

  /// Starts it over [backend], which tells it of every record it stores
  /// from now on.
  static Future<SocketIoTestServer> start(
    FakeBackend backend, {
    SocketIoFeed? feed,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final socketIo = SocketIoTestServer._(server, feed ?? SocketIoFeed());
    backend.onChanged = socketIo.feed.recordChanged;
    server.listen((request) => unawaited(socketIo._serve(request, backend)));
    return socketIo;
  }

  final HttpServer _server;

  /// The feed itself: who is connected (`clientCountOf`).
  final SocketIoFeed feed;

  /// How many transports were upgraded: every handshake that got as far as
  /// a socket.
  int upgrades = 0;

  /// Where the app's backend is, for the socket.io client: the requests go
  /// to the backend in memory whatever the host.
  Uri get url => Uri.parse(
    'http://${InternetAddress.loopbackIPv4.address}:${_server.port}',
  );

  Future<void> _serve(HttpRequest request, FakeBackend backend) async {
    // The backend's route: `/socket_io/`, Engine.IO 4, the websocket
    // transport — anything else is refused before an upgrade.
    if (request.uri.path != '/socket_io/' ||
        SocketIoFeed.checkHandshake(request.uri.queryParameters) != null ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    upgrades++;
    feed.accept(
      IOWebSocketChannel(socket),
      handshakeToken: request.uri.queryParameters['token'],
      signIn: (token) {
        final user = backend.tokens[token];
        if (user == null || backend.takeFeedRefusal(user)) return null;
        return user;
      },
    );
  }

  Future<void> close() async {
    await feed.close();
    await _server.close(force: true);
  }

  /// Takes away what the test binding puts in front of dart:io's
  /// `HttpClient` — it answers every request with a `400`, a WebSocket's
  /// upgrade too — until the test file is done.
  static void realHttp() {
    HttpOverrides? mocked;
    setUpAll(() {
      mocked = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDownAll(() => HttpOverrides.global = mocked);
  }
}
