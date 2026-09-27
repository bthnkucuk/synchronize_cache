import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `GET /simulate/state` — what the caller has armed:
///
/// ```json
/// {"user": "alice",
///  "armed": {"fail_writes": {"status": 422, "requests": 97, "id": "…"},
///            "delay": {"milliseconds": 6000, "requests": 1, "target": "api"}}}
/// ```
///
/// Each armed hook is under its own name, in the shape of the body that arms
/// it, with what is left of it; one that was used up or disarmed is not
/// there. The caller is the user of the token the request carries, or else
/// `?user=alice` — nobody sees anybody else's. The Sync lab reads this for
/// its ARMED badges, so that they say what the server will actually do
/// rather than what the screen remembers having asked for.
Response onRequest(RequestContext context) {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: 405);
  }

  try {
    final user = actingUser(
      context,
      context.request.uri.queryParameters['user'],
    );
    return Response.json(
      body: {
        'user': user,
        'armed': context.read<SimulationService>().armedFor(user),
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  }
}
