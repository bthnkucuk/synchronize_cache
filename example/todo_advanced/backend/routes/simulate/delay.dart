import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/delay` — body:
/// `{"milliseconds": 6000, "requests": 1, "target": "attachments"}`.
///
/// Arms an artificial delay for the next requests, simulating a stalled
/// connection.
///
/// `target` says what stalls: `api` (the default — `/todos`, `/notes` and
/// `/health`, which is what every scenario written so far expects) or
/// `attachments`, the downloads from `GET /attachments/{id}`. A delay armed
/// for one is never consumed by the other, so "the sync is slow" and "the
/// document behind this note is slow" stay separate experiments.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final milliseconds = json['milliseconds'] as int?;
    final requests = json['requests'] as int? ?? 1;
    final targetName = json['target'] as String?;

    if (milliseconds == null || milliseconds < 0 || milliseconds > 60000) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'milliseconds must be between 0 and 60000'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    final target = targetName == null
        ? DelayTarget.api
        : DelayTarget.byName(targetName);
    if (target == null) {
      return Response(
        statusCode: 400,
        body: jsonEncode({'error': 'target must be one of: api, attachments'}),
        headers: {'Content-Type': 'application/json'},
      );
    }

    context.read<SimulationService>().delayNextRequests(
      Duration(milliseconds: milliseconds),
      count: requests,
      target: target,
    );

    return Response(
      body: jsonEncode({
        'message': 'Delay armed',
        'requests': requests,
        'target': target.name,
      }),
      headers: {'Content-Type': 'application/json'},
    );
  } catch (_) {
    return Response(
      statusCode: 400,
      body: jsonEncode({'error': 'Invalid request body'}),
      headers: {'Content-Type': 'application/json'},
    );
  }
}
