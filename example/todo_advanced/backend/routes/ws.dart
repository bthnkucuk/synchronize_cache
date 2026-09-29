import 'dart:async';

import 'package:dart_frog/dart_frog.dart';
import 'package:dart_frog_web_socket/dart_frog_web_socket.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';
import 'package:todo_advanced_backend/services/change_hub.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// The close code of a feed that is not signed in: in the 4000–4999 range
/// an application may use, and the one a wake listener reads as "refused" —
/// a browser cannot see the status of a refused handshake, but it can read
/// this.
const unauthorizedCloseCode = 4401;

/// `GET /ws` — the live change feed, signed in.
///
/// The app connects with the user's token — `/ws?token=<token>`, since a
/// browser cannot put headers on a WebSocket; `Authorization: Bearer …`
/// works where headers can be sent — and listens; it never has to
/// send anything. Without a token the server knows, the socket is closed at
/// once with [unauthorizedCloseCode]. Two frames exist, both JSON text:
///
/// ```json
/// {"type": "hello",   "clients": 2}
/// {"type": "changed", "kind": "todos", "userId": "alice", "id": "…", "at": "2026-09-19T…Z", "device": "B"}
/// ```
///
/// The app is in its user's room: `hello` counts that user's apps, and a
/// `changed` frame comes for that user's records only. `device` is the
/// device that wrote the change — the `X-Device-Id` of the request that
/// stored it — and is left out when it did not say; an app skips the frames
/// of its own writes by it.
///
/// A `changed` frame is a *hint*, not data: it says "this kind moved on, ask
/// for it". The client answers with its normal pull, which is what makes a
/// second app instance update within a second instead of at its next timer
/// tick. Nothing breaks without this socket — the app just waits longer.
Future<Response> onRequest(RequestContext context) async {
  final hub = context.read<ChangeHub>();
  final request = context.request;
  final token =
      request.uri.queryParameters['token'] ??
      bearerToken(request.headers['authorization']);
  final userId = context.read<UserDirectory>().userOf(token);
  // `POST /simulate/refuse_feed`: refused as if the token were unknown.
  final refused = userId != null && _refusedBySimulation(context, userId);

  final handler = webSocketHandler(
    (channel, protocol) {
      if (userId == null || refused) {
        unawaited(
          channel.sink.close(
            unauthorizedCloseCode,
            'Sign in first: /ws?token=<token from POST /auth/login>',
          ),
        );
        return;
      }
      final client = hub.add(userId, channel.sink.add);
      channel.sink.add(hub.helloFrame(userId));

      // Nothing is expected from the client, but the stream still has to be
      // listened to: without a subscription the channel never notices that
      // the socket closed and the hub would keep a dead client forever.
      channel.stream.listen(
        (_) {},
        onDone: () => hub.remove(client),
        onError: (Object _) => hub.remove(client),
        cancelOnError: true,
      );
    },
    // Round-trip keep-alive: a tab that was closed without a proper close
    // frame (or a laptop that went to sleep) is noticed within a minute.
    pingInterval: const Duration(seconds: 30),
  );

  return handler(context);
}

/// Whether `POST /simulate/refuse_feed` armed a refusal of [userId]'s feed —
/// used up by this handshake. A server without the simulations refuses
/// nothing.
bool _refusedBySimulation(RequestContext context, String userId) {
  try {
    return context.read<SimulationService>().takeFeedRefusal(user: userId);
  } on StateError {
    return false;
  }
}
