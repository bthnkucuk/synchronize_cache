import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart' show deviceOf;
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/reminder` — body:
/// `{"id": "<todo id>", "text": "…", "user"?: "alice"}`.
///
/// "A server-side job appended a reminder to this todo." With a token or
/// a `user` the todo has to be that user's, otherwise `404`.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  final simulationService = context.read<SimulationService>();

  try {
    final body = await context.request.body();
    final json = jsonDecode(body) as Map<String, dynamic>;

    final id = json['id'] as String?;
    final text = json['text'] as String?;
    final user = actingUserIfAny(context, json['user']);

    if (id == null || text == null) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'Missing required fields: id, text'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    final todo = simulationService.addReminder(
      id,
      text,
      user: user,
      device: deviceOf(context.request, json['device']),
    );

    if (todo == null) {
      return Response(
        statusCode: 404,
        body: jsonEncode({'error': 'Todo not found'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    return Response(
      body: jsonEncode({'message': 'Reminder added', 'todo': todo.toJson()}),
      headers: {'Content-Type': 'application/json'},
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } catch (_) {
    return Response(
      statusCode: 400,
      body: jsonEncode({'error': 'Invalid request body'}),
      headers: {'Content-Type': 'application/json'},
    );
  }
}
