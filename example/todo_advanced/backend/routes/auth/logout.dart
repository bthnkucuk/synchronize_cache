import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

/// `POST /auth/logout` — invalidates the token the request is made with.
///
/// Every later request with it is refused with `401`, exactly as an expired
/// token would be — which is also how the example produces one on purpose.
/// Other tokens of the same user stay valid.
Response onRequest(RequestContext context) {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  // The middleware only lets a valid token through, so there is one here.
  final token = bearerToken(context.request.headers['authorization'])!;
  context.read<UserDirectory>().logout(token);
  return Response(statusCode: 204);
}
