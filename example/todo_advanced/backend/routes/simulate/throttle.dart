import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/throttle` — body: `{"requests": 1, "retryAfter": 2,
/// "kind"?: "readings", "user"?: "alice"}`.
///
/// The caller's next write request(s) — to `kind` only, when it is given,
/// a `POST /batch` that carries an operation of it included — answer
/// `429 Too Many Requests` with `Retry-After: <retryAfter>` (seconds) and
/// are not applied: a server that asks the client to slow down and says for
/// how long, which the client's transport should wait instead of its own
/// backoff. For the caller: the user of the token the request carries, or
/// else the `user` it names; nobody else's writes are throttled.
///
/// `requests: 0` disarms it.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final requests = json['requests'] as int? ?? 1;
    final retryAfter = json['retryAfter'] as int? ?? 2;
    final kind = json['kind'] as String?;
    if (requests < 0 || requests > 100 || retryAfter < 0 || retryAfter > 60) {
      throw const FormatException('requests / retryAfter');
    }
    context.read<SimulationService>().throttleNextWrites(
      user: user,
      retryAfter: retryAfter,
      count: requests,
      kind: kind,
    );
    return Response.json(
      body: {
        'message': 'Throttle armed',
        'user': user,
        'requests': requests,
        'retryAfter': retryAfter,
        'kind': ?kind,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'requests must be 0-100 and retryAfter 0-60 seconds'},
    );
  }
}
