import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/empty_page` — body:
/// `{"pages": 1, "kind": "notes", "user"?: "alice"}`.
///
/// The caller's next list request(s) return `{"items": [], "nextPageToken":
/// ...}`: an empty page that is not the last one. With `kind` only
/// `GET /todos` or only `GET /notes` is affected, so a pull of the other
/// kind cannot consume the experiment first. The caller is the user of the
/// token the request carries, or else the `user` it names.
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
    final pages = json['pages'] as int? ?? 1;
    final kind = json['kind'] as String?;
    if (pages < 1 || pages > 100) throw const FormatException('pages');

    context.read<SimulationService>().answerNextListsWithEmptyPage(
      user: user,
      count: pages,
      kind: kind,
    );
    return Response.json(
      body: {
        'message': 'Empty page armed',
        'user': user,
        'pages': pages,
        'kind': ?kind,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'pages must be between 1 and 100'},
    );
  }
}
