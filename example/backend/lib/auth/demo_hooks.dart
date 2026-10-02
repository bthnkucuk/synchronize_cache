import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/auth/authentication.dart';

/// The environment variable that turns the test hooks — `/reset` and
/// `/simulate/*` — on (`on`) or off (`off`) whatever the server runs as.
const demoHooksVariable = 'DEMO_HOOKS';

/// Whether this server answers the test hooks — `/reset` and `/simulate/*`.
///
/// They act for the user a request names, without a token (`{"user":
/// "alice"}`), and a hook pointed at a record finds it by its id alone:
/// whoever reaches them wipes, edits, reads and slows down anybody's
/// records. That is what the demo's Sync lab, its scenarios and the tests
/// need, and nothing a server anybody else reaches may answer (security
/// pass, 2026-10-02).
///
/// So they are answered by a server that runs with asserts on — `dart_frog
/// dev`, `dart test` — and not by a build (`dart_frog build`, a compiled
/// executable), unless [environment] says otherwise: `DEMO_HOOKS=on` or
/// `DEMO_HOOKS=off`.
bool demoHooksEnabled({Map<String, String>? environment}) {
  switch ((environment ?? Platform.environment)[demoHooksVariable]) {
    case 'on':
      return true;
    case 'off':
      return false;
  }
  var development = false;
  // Only evaluated with asserts on.
  assert(development = true, 'never fails');
  return development;
}

/// Answers the test hooks `404`, as a server without them would, unless
/// [enabled] — see [demoHooksEnabled].
Middleware demoHooks({required bool enabled}) {
  return (handler) {
    return (context) {
      if (!enabled && actsForCaller(context.request.uri)) {
        return Response.json(
          statusCode: HttpStatus.notFound,
          body: {'error': 'Route not found'},
        );
      }
      return handler(context);
    };
  };
}
