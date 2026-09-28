import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/edit` — body: `{"kind": "tags", "id": "tag-1",
/// "fields": {"name": "team"}, "user"?: "alice", "device"?: "B"}`.
///
/// "Another device changed these fields of this record" — of a kind of the
/// conflict-strategy cases (`tags`, `preferences`, `progress`, `counters`);
/// `/simulate/prioritize` and `/simulate/edit_note` are the todos' and the
/// notes'. Only the fields named change. The record is stamped with the
/// device the request names (`X-Device-Id`, or `"device"`), else as the
/// server's own change, and gets a new version: the next push of a queued
/// edit of it is a conflict, which the kind's strategy settles.
///
/// With a token or a `user` the record has to be that user's, otherwise
/// `404`.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;
    final kind = json['kind'];
    final id = json['id'];
    final fields = json['fields'];
    final user = actingUserIfAny(context, json['user']);
    if (kind is! String || id is! String || fields is! Map<String, dynamic>) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'Missing required fields: kind, id, fields'},
      );
    }
    final record = context.read<SimulationService>().editCaseRecord(
      kind,
      id,
      fields,
      user: user,
      device: deviceOf(context.request, json['device']),
    );
    if (record == null) {
      return Response.json(
        statusCode: 404,
        body: {'error': 'Record not found'},
      );
    }
    return Response.json(body: record.toJson());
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
