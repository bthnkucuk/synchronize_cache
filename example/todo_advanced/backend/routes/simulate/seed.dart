import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/seed` — body: `{"kind": "tags", "count": 1200,
/// "prefix"?: "seed", "fields"?: {"color": "sky"}, "user"?: "alice",
/// "device"?: "B"}`.
///
/// "Another device wrote this many records at once" — of a kind of the
/// conflict-strategy cases: ids `{prefix}-1` … `{prefix}-{count}`, each
/// named after its number, stamped with the device the request names
/// (`X-Device-Id`, or `"device"`), else as the server's own. A pull of them
/// takes several pages (the cursor moves page by page), and every write
/// wakes the connected apps — a burst the wake listener turns into one
/// pull. At most `SimulationService.maxSeed` at once.
///
/// For the caller: the user of the token the request carries, or else the
/// `user` it names.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);
    final kind = json['kind'];
    final count = json['count'];
    final prefix = json['prefix'] ?? 'seed';
    final fields = json['fields'] ?? const <String, dynamic>{};
    if (kind is! String ||
        count is! int ||
        count < 1 ||
        count > SimulationService.maxSeed ||
        prefix is! String ||
        prefix.isEmpty ||
        fields is! Map<String, dynamic>) {
      return Response.json(
        statusCode: 400,
        body: {
          'error':
              'kind, and count 1-${SimulationService.maxSeed}, are required',
        },
      );
    }
    final written = context.read<SimulationService>().seedCaseRecords(
      kind,
      count,
      user: user,
      prefix: prefix,
      fields: fields,
      device: deviceOf(context.request, json['device']),
    );
    if (written == null) {
      return Response.json(
        statusCode: 404,
        body: {'error': 'No such kind: $kind'},
      );
    }
    return Response.json(
      body: {'kind': kind, 'count': written.length, 'user': user},
    );
  } on InvalidRecord catch (e) {
    return Response.json(statusCode: 400, body: {'error': e.message});
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }
}
