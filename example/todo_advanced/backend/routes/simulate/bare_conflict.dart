import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/bare_conflict` — body: `{"requests": 1, "user"?: "alice"}`.
///
/// The caller's next write(s) to `/todos` or `/notes` are answered with
/// `409 {"error": "conflict"}` — a conflict status without the current
/// record — and are not applied. The caller is the user of the token the
/// request carries, or else the `user` it names.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final body = await context.request.body();
    final json = body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final requests = json['requests'] as int? ?? 1;
    if (requests < 1 || requests > 100) {
      throw const FormatException('requests');
    }

    context.read<SimulationService>().answerNextWritesWithBareConflict(
      user: user,
      count: requests,
    );
    return Response.json(
      body: {
        'message': 'Bare conflict armed',
        'user': user,
        'requests': requests,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'requests must be between 1 and 100'},
    );
  }
}
