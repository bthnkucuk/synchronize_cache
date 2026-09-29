import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

/// The signed-in user a request is made for, provided by [authentication]
/// to every route that requires one.
///
/// Every other request gets an `AuthenticatedUser?`: the user of the token
/// it carries, or `null` without one — `context.read<AuthenticatedUser?>()`.
/// That is how the `/simulate/*` hooks and `/reset` know whom they act for,
/// and whose armed delay a `/health` probe is.
final class const AuthenticatedUser(
  /// The user id: what `POST /auth/login` answered as `userId`.
  final String id,
);

/// Whether a request to [uri] needs a valid `Authorization: Bearer <token>`.
///
/// The sync API — every kind, and `/batch` — and the attachments carry
/// users' data. `/auth/login`, `/health`, `/ws`, `/reset` and the
/// `/simulate/*` hooks do not: the hooks and the reset act for the user
/// whose token they carry, or for the one their body names — see
/// [actsForCaller].
bool requiresSignIn(Uri uri) => switch (uri.pathSegments) {
  [
    'todos' ||
        'notes' ||
        'tags' ||
        'preferences' ||
        'progress' ||
        'counters' ||
        'labels' ||
        'checklists' ||
        'checklist_items' ||
        'readings' ||
        'batch' ||
        'attachments',
    ...,
  ] =>
    true,
  ['auth', 'me' || 'logout'] => true,
  _ => false,
};

/// Whether a request to [uri] acts for its caller without needing a token:
/// the `/simulate/*` hooks and `/reset`, which work on one user's records
/// and experiments.
///
/// A token such a request carries has to be valid — a stale one is `401`,
/// as on the sync API, rather than silently acting for nobody. Without a
/// token the request names its user (`{"user": "alice"}`), which is how the
/// `curl` examples of the README drive them.
bool actsForCaller(Uri uri) => switch (uri.pathSegments) {
  ['simulate', ...] || ['reset'] => true,
  _ => false,
};

/// A `/simulate/*` hook or `/reset` that cannot tell whom it is for, or is
/// asked to act for somebody else than its token's user. The route answers
/// [statusCode] with `{"error": message}`.
final class const CallerRefused(final int statusCode, final String message)
    implements Exception {
  @override
  String toString() => 'CallerRefused($statusCode): $message';
}

/// Whom a `/simulate/*` hook that arms something for later, or `/reset`,
/// acts for: the user whose token the request carries, or else the one it
/// [named] — the body's `user`. One of the two is required: an experiment
/// armed for nobody would be consumed by everybody.
///
/// Throws [CallerRefused]: `400` when neither says, or the name is one
/// nobody can sign in with; `403` when the body names somebody other than
/// the token's user — a token speaks for its own user only.
String actingUser(RequestContext context, Object? named) =>
    actingUserIfAny(context, named) ??
    (throw const CallerRefused(
      400,
      'Say whose experiment this is: send Authorization: Bearer <token>, or '
      'name the user, {"user": "alice"}',
    ));

/// Like [actingUser], for the hooks that act right away on a record they
/// are pointed at: `null` when neither the token nor the body says, and the
/// hook then finds the record by its id alone.
String? actingUserIfAny(RequestContext context, Object? named) {
  final String? user;
  try {
    user = optionalUser(named);
  } on InvalidUserName catch (e) {
    throw CallerRefused(400, e.message);
  }
  final caller = context.read<AuthenticatedUser?>()?.id;
  if (caller != null && user != null && user != caller) {
    throw CallerRefused(
      403,
      'This token is $caller\'s; it cannot act for $user',
    );
  }
  return caller ?? user;
}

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
/// to sign in again. The same goes for a stale token on an [actsForCaller]
/// path. Every other request passes, as the user of its token or as nobody
/// (`AuthenticatedUser?`). Runs before any armed simulation, so a refused
/// request consumes no delay and no simulated failure.
Middleware authentication(UserDirectory users) {
  return (handler) {
    return (context) async {
      final request = context.request;
      final token = bearerToken(request.headers['authorization']);
      final userId = users.userOf(token);
      final needed = requiresSignIn(request.uri);

      if (userId == null &&
          (needed || (token != null && actsForCaller(request.uri)))) {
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

      final user = userId == null ? null : AuthenticatedUser(userId);
      final known = context.provide<AuthenticatedUser?>(() => user);
      return handler(
        user == null ? known : known.provide<AuthenticatedUser>(() => user),
      );
    };
  };
}
