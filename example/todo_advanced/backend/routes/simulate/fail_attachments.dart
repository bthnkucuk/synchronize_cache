import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/fail_attachments` — body:
/// `{"requests": 2, "status": 503, "user"?: "alice"}`.
///
/// The caller's next `requests` downloads from `GET /attachments/{id}` fail
/// with that status: `503` for a storage backend that is down, `404` for a
/// document that was never uploaded, `429` for a rate limit. The notes
/// themselves keep syncing — that is the experiment: does a client that
/// cannot fetch the text behind a record retry it, and does it keep the
/// record meanwhile? The caller is the user of the token the request
/// carries, or else the `user` it names.
///
/// Nothing else consumes these slots, and this consumes nobody else's: an
/// armed `fail_writes` or `fail_lists` is untouched by a download, and a
/// scenario about the sync API cannot use up the download failures.
///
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
    final requests = json['requests'] as int? ?? 1;
    final status = json['status'] as int? ?? 503;
    if (requests < 0 || requests > 100 || status < 400 || status > 599) {
      throw const FormatException('range');
    }

    context.read<SimulationService>().failNextAttachments(
      user: user,
      status: status,
      count: requests,
    );
    return Response.json(
      body: {
        'message': 'Attachment failures armed',
        'user': user,
        'status': status,
        'requests': requests,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'requests 0-100, status 400-599'},
    );
  }
}
