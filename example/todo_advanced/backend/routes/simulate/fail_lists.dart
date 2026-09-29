import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/fail_lists` — body: `{"after": 1, "requests": 1,
/// "status": 503, "kind"?: "tags", "user"?: "alice"}`.
///
/// Lets the caller's next `after` list requests through and fails the next
/// `requests` with `status`: a connection that drops in the middle of a long
/// download, such as a full resync. With `kind` only `GET /<kind>` counts
/// and fails — a sync pulls every kind at once, and without it the cut
/// lands on whichever request comes second. `requests` as many as the
/// client's attempts per request (the demo's transport tries twice) makes
/// the pull fail rather than be retried away. The caller is the user of
/// the token the request carries, or else the `user` it names.
/// `requests: 0` disarms it.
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
    final after = json['after'] as int? ?? 0;
    final requests = json['requests'] as int? ?? 1;
    final status = json['status'] as int? ?? 503;
    final kind = json['kind'] as String?;
    if (after < 0 || requests < 0 || requests > 100 || status < 400) {
      throw const FormatException('range');
    }
    if (kind != null && kind.isEmpty) throw const FormatException('kind');

    context.read<SimulationService>().failListsAfter(
      user: user,
      after: after,
      count: requests,
      status: status,
      kind: kind,
    );
    return Response.json(
      body: {
        'message': 'List failures armed',
        'user': user,
        'after': after,
        'requests': requests,
        'kind': ?kind,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {
        'error': 'after >= 0, requests 0-100, status >= 400, kind non-empty',
      },
    );
  }
}
