import 'package:dart_frog/dart_frog.dart';
import 'package:dart_frog_web_socket/dart_frog_web_socket.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/services/socket_io_feed.dart';

/// `GET /socket_io/?EIO=4&transport=websocket` — the live change feed in
/// socket.io's shape, beside `/ws`: the same changes, the same rooms, the same
/// sign-in, for a socket.io client ([SocketIoFeed]).
///
/// A client connects with the websocket transport and this path — socket.io's
/// usual `/socket.io` cannot be a route here: dart_frog names a route's import
/// after its directory, and a dot is no name —
///
/// ```dart
/// io.io('http://localhost:8080', io.OptionBuilder()
///     .setTransports(['websocket'])
///     .setPath('/socket_io')
///     .setAuth({'token': token}) // from POST /auth/login
///     .build());
/// ```
///
/// and is in its user's room once its CONNECT is signed in: the auth
/// payload's `token`, else the upgrade's `?token=` or `Authorization:
/// Bearer` — `/ws`'s ways. A token the server does not know is refused, and
/// so is one whose user armed `POST /simulate/refuse_feed`: the client's
/// `connect_error`, "Sign in first…". Then `sync:wake` follows every write of
/// that user's records: `{"kind", "userId", "id", "at", "device"}`.
///
/// Not Engine.IO 4, not the websocket transport, or a long-polling session to
/// carry on: Engine.IO's error, `400 {"code", "message"}`, and no upgrade.
Future<Response> onRequest(RequestContext context) async {
  final request = context.request;
  final query = request.uri.queryParameters;
  final error = SocketIoFeed.checkHandshake(query);
  if (error != null) {
    return Response.json(
      statusCode: 400,
      body: {'code': error.code, 'message': error.message},
    );
  }
  final feed = context.read<SocketIoFeed>();
  final users = context.read<UserDirectory>();

  final handler = webSocketHandler(
    (channel, protocol) => feed.accept(
      channel,
      handshakeToken:
          query['token'] ?? bearerToken(request.headers['authorization']),
      signIn: (token) {
        final user = users.userOf(token);
        // `POST /simulate/refuse_feed`: refused as if the token were unknown.
        if (user == null || _refusedBySimulation(context, user)) return null;
        return user;
      },
    ),
    // No WebSocket ping: Engine.IO's heartbeat is the feed's own.
  );

  return handler(context);
}

/// Whether `POST /simulate/refuse_feed` armed a refusal of [userId]'s live
/// feed — used up by this CONNECT, as by a `/ws` handshake. A server without
/// the simulations refuses nothing.
bool _refusedBySimulation(RequestContext context, String userId) {
  try {
    return context.read<SimulationService>().takeFeedRefusal(user: userId);
  } on StateError {
    return false;
  }
}
