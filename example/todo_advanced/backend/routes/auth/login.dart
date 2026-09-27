import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

/// `POST /auth/login` — body: `{"user": "alice"}`.
///
/// Answers `{"userId": "alice", "token": "<opaque>"}`. Users are names and
/// there is no password: this is a showcase of what a backend does with a
/// signed-in user, not of how one proves who they are. The token goes into
/// `Authorization: Bearer <token>` on every `/todos`, `/notes` and
/// `/attachments` request, and the records those requests read and write are
/// that user's.
///
/// Every call returns a new token, so two devices of one user hold two.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  final Object? name;
  try {
    final body = await context.request.body();
    name = (jsonDecode(body) as Map<String, dynamic>)['user'];
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Send a JSON body: {"user": "<name>"}'},
    );
  }

  if (name is! String) {
    return Response.json(
      statusCode: 400,
      body: {'error': 'user is required: {"user": "<name>"}'},
    );
  }

  try {
    final credentials = context.read<UserDirectory>().login(name);
    return Response.json(
      body: {'userId': credentials.userId, 'token': credentials.token},
    );
  } on InvalidUserName catch (e) {
    return Response.json(statusCode: 400, body: {'error': e.message});
  }
}
