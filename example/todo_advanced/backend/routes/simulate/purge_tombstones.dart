import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/purge_tombstones` — body: `{"kind"?: "checklists",
/// "user"?: "alice"}`.
///
/// The server forgets the caller's tombstones — of `kind`, or of every kind
/// — the way a server that keeps deletes only so long does. A device whose
/// cursor is behind them never learns of those deletes: its rows stay,
/// until a full resync that clears its tables. Answers how many went, by
/// kind: `{"purged": {"checklists": 1}}`.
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
    final kind = json['kind'] as String?;
    final purged = context.read<SimulationService>().purgeTombstones(
      user: user,
      kind: kind,
    );
    if (purged == null) {
      return Response.json(
        statusCode: 404,
        body: {'error': 'No such kind: $kind'},
      );
    }
    return Response.json(body: {'purged': purged, 'user': user});
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }
}
