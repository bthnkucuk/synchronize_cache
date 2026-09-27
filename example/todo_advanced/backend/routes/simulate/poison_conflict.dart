import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/poison_conflict` — body:
/// `{"id": "…", "requests": 5, "user"?: "alice"}`.
///
/// The next conflict answer(s) (`409`) to the caller about that record carry
/// a `current` whose fields are `null` — a record the client's model cannot
/// read. The caller is the user of the token the request carries, or else
/// the `user` it names. `requests: 0` disarms it.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final id = json['id'] as String?;
    final requests = json['requests'] as int? ?? 1;
    if (id == null || id.isEmpty || requests < 0 || requests > 100) {
      throw const FormatException('id / requests');
    }

    context.read<SimulationService>().poisonNextConflicts(
      user: user,
      entityId: id,
      count: requests,
    );
    return Response.json(
      body: {
        'message': 'Poisoned conflicts armed',
        'user': user,
        'id': id,
        'requests': requests,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'id is required; requests must be between 0 and 100'},
    );
  }
}
