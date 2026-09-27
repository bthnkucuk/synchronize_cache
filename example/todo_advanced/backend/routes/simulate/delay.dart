import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/delay` — body:
/// `{"milliseconds": 6000, "requests": 1, "target": "attachments",
/// "user"?: "alice"}`.
///
/// Arms an artificial delay for the caller's next requests, simulating a
/// stalled connection. The caller is the user of the token the request
/// carries, or else the `user` it names; nobody else's requests slow down.
///
/// `target` says what stalls: `api` (the default — `/todos`, `/notes` and
/// the `/health` probes that carry the caller's token, which is what every
/// scenario written so far expects) or `attachments`, the downloads from
/// `GET /attachments/{id}`. A delay armed for one is never consumed by the
/// other, so "the sync is slow" and "the document behind this note is slow"
/// stay separate experiments.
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
    final milliseconds = json['milliseconds'] as int?;
    final requests = json['requests'] as int? ?? 1;
    final targetName = json['target'] as String?;

    if (milliseconds == null || milliseconds < 0 || milliseconds > 60000) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'milliseconds must be between 0 and 60000'},
      );
    }

    final target = targetName == null
        ? DelayTarget.api
        : DelayTarget.byName(targetName);
    if (target == null) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'target must be one of: api, attachments'},
      );
    }

    context.read<SimulationService>().delayNextRequests(
      Duration(milliseconds: milliseconds),
      user: user,
      count: requests,
      target: target,
    );

    return Response.json(
      body: {
        'message': 'Delay armed',
        'user': user,
        'requests': requests,
        'target': target.name,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }
}
