import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

/// The signed-in user a request is made for, provided by [authentication]
/// to every route that requires one.
final class const AuthenticatedUser(
  /// The user id: what `POST /auth/login` answered as `userId`.
  final String id,
);

/// Whether a request to [uri] needs a valid `Authorization: Bearer <token>`.
///
/// The sync API and the attachments carry users' data. `/auth/login`,
/// `/health`, `/ws`, `/reset` and the `/simulate/*` hooks do not: the hooks
/// and the reset are test switches that act on behalf of a user they are
/// told about.
bool requiresSignIn(Uri uri) => switch (uri.pathSegments) {
  ['todos' || 'notes' || 'attachments', ...] => true,
  ['auth', 'me' || 'logout'] => true,
  _ => false,
};

/// The token in an `Authorization: Bearer <token>` header, or `null`.
String? bearerToken(String? authorization) {
  if (authorization == null) return null;
  const scheme = 'bearer ';
  if (authorization.length <= scheme.length ||
      authorization.substring(0, scheme.length).toLowerCase() != scheme) {
    return null;
  }
  final token = authorization.substring(scheme.length).trim();
  return token.isEmpty ? null : token;
}

/// Refuses requests to [requiresSignIn] paths that do not carry a valid
/// token, and tells the routes behind it who the caller is.
///
/// A missing token and a token the server does not know (signed out, or
/// issued before a restart) are both `401`: the client's answer to either is
/// to sign in again. Runs before any armed simulation, so a refused request
/// consumes no delay and no simulated failure.
Middleware authentication(UserDirectory users) {
  return (handler) {
    return (context) async {
      final request = context.request;
      if (!requiresSignIn(request.uri)) return handler(context);

      final token = bearerToken(request.headers['authorization']);
      final userId = users.userOf(token);
      if (userId == null) {
        return Response.json(
          statusCode: 401,
          headers: {'WWW-Authenticate': 'Bearer'},
          body: {
            'error': token == null
                ? 'Sign in first: POST /auth/login {"user": "<name>"}, then '
                      'send Authorization: Bearer <token>'
                : 'This token is not valid any more (signed out, or issued '
                      'before the server restarted). Sign in again with '
                      'POST /auth/login',
          },
        );
      }

      final user = AuthenticatedUser(userId);
      return handler(context.provide<AuthenticatedUser>(() => user));
    };
  };
}
