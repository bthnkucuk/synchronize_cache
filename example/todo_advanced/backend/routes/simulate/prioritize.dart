import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart' show deviceOf;
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/prioritize` — body:
/// `{"id": "<todo id>", "priority": 1, "user"?: "alice"}`.
///
/// "Another device changed this todo's priority." The record is stamped with
/// the device the request names (`X-Device-Id`, or `"device"`), else as the
/// server's own change. With a token or a `user`
/// the todo has to be that user's, otherwise `404` — the answer the sync API
/// gives for somebody else's record.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  final simulationService = context.read<SimulationService>();

  try {
    final body = await context.request.body();
    final json = jsonDecode(body) as Map<String, dynamic>;

    final id = json['id'] as String?;
    final priority = json['priority'] as int?;
    final user = actingUserIfAny(context, json['user']);

    if (id == null || priority == null) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'Missing required fields: id, priority'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    if (priority < 1 || priority > 5) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'Priority must be between 1 and 5'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    final todo = simulationService.changePriority(
      id,
      priority,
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
      body: jsonEncode({'message': 'Priority changed', 'todo': todo.toJson()}),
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
