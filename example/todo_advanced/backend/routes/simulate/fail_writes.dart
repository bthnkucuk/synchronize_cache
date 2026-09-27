import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/fail_writes` — body:
/// `{"status": 401, "requests": 6, "id": "<entity id>", "user"?: "alice"}`.
///
/// The caller's next write(s) to `/todos` or `/notes` fail with that status
/// and are not applied: `401` for an expired token, `503` for an outage,
/// `429` for rate limiting, `422` for a record the server refuses. The
/// caller is the user of the token the request carries, or else the `user`
/// it names; nobody else's writes fail.
///
/// With `id` only writes to that one record fail, and only they consume a
/// slot. That is the difference between "everything is stuck" and "one
/// poisoned item is stuck": with `{"status": 422, "requests": 100, "id": …}`
/// that record burns through the client's retry budget and lands in the
/// stuck list, while every other record keeps syncing normally.
///
/// `requests: 0` disarms it — the caller's, nobody else's.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final status = json['status'] as int?;
    final requests = json['requests'] as int? ?? 1;
    final id = json['id'] as String?;
    if (status == null ||
        status < 400 ||
        status > 599 ||
        requests < 0 ||
        requests > 100) {
      throw const FormatException('status / requests');
    }

    context.read<SimulationService>().failNextWrites(
      user: user,
      status: status,
      count: requests,
      entityId: id,
    );
    return Response.json(
      body: {
        'message': 'Write failures armed',
        'user': user,
        'status': status,
        'requests': requests,
        'id': ?id,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'status must be 400-599 and requests between 0 and 100'},
    );
  }
}
