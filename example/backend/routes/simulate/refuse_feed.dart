import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/services/simulation_service.dart';

/// `POST /simulate/refuse_feed` — body: `{"handshakes": 1, "user"?: "alice"}`.
///
/// The caller's next `handshakes` connections to the live feed are refused
/// the way a token the server does not know is: a `GET /ws` socket is closed
/// at once with `4401`, a socket.io CONNECT on `/socket_io/` is answered with
/// its CONNECT_ERROR — each uses up one, whichever feed it is. Nothing else
/// changes — the token stays good, and the REST API answers as always — so
/// the refusal is the feed's alone, and nothing but the feed's own reading
/// of it can notice it: the Lab's experiment 02 drops the feed after arming
/// it, and the app is expected to sign in again and connect at once (QA
/// round 3's N12, and round 2's F4). For the caller: the user of the token
/// the request carries, or else the `user` it names.
///
/// `handshakes: 0` disarms it.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  try {
    final body = await context.request.body();
    final json = body.trim().isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final handshakes = json['handshakes'] as int? ?? 1;
    if (handshakes < 0 || handshakes > 10) {
      throw const FormatException('handshakes');
    }
    context.read<SimulationService>().refuseNextFeeds(
      user: user,
      count: handshakes,
    );
    return Response.json(
      body: {
        'message': handshakes == 0
            ? 'Live feed accepted again'
            : 'Live feed refused for the next $handshakes handshake(s)',
        'user': user,
        'handshakes': handshakes,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'handshakes must be 0-10'},
    );
  }
}
