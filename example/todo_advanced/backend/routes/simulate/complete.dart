import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/complete` — body (optional): `{"user": "alice"}`.
///
/// "A server-side job completed every overdue todo" — of one user: the user
/// of the token the request carries, or the one named, or, with neither, the
/// first user that ever signed in (`alice` when nobody has yet). A job that
/// touched everybody's todos at once would make every connected user's app
/// pull at the same moment.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  final String? named;
  try {
    final body = await context.request.body();
    final json = body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    named = actingUserIfAny(context, json['user']);
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }

  final user = named ?? context.read<UserDirectory>().defaultUser;
  final completed = context.read<SimulationService>().autoCompleteOverdue(
    user: user,
  );

  return Response(
    body: jsonEncode({
      'message': 'Auto-completed ${completed.length} overdue todos of $user',
      'user': user,
      'todos': completed.map((t) => t.toJson()).toList(),
    }),
    headers: {'Content-Type': 'application/json'},
  );
}
