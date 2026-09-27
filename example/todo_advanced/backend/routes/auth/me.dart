import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';

/// `GET /auth/me` — who the token in `Authorization: Bearer <token>` belongs
/// to: `{"userId": "alice"}`.
///
/// Without a valid token the request never gets here: the authentication
/// middleware answers `401`, which is what a client checks a remembered
/// token with.
Response onRequest(RequestContext context) {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: 405);
  }
  return Response.json(body: {'userId': context.read<AuthenticatedUser>().id});
}
