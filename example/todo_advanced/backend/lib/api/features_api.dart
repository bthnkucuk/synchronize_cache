import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/models/case_record.dart';
import 'package:todo_advanced_backend/repositories/case_record_repository.dart';
import 'package:todo_advanced_backend/repositories/sync_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';
import 'package:todo_advanced_backend/utils/server_clock.dart';

/// What the feature tables' kinds need beyond the generic sync API: a
/// checklist's delete that tombstones its items, and `POST /batch`.

/// Tombstones [userId]'s live items of the checklist [checklistId] — what
/// a delete of the checklist does to its children, so that every device
/// learns of their delete at its next pull (as tombstones), stamped with
/// the device that deleted the checklist. Returns how many.
int tombstoneChecklistItems(
  CaseRecords records, {
  required String userId,
  required String checklistId,
  String? deviceId,
}) {
  final items = records['checklist_items']!;
  final children = [
    for (final item in items.list(userId: userId, limit: 1 << 30))
      if (item.fields['checklist_id'] == checklistId) item,
  ];
  for (final item in children) {
    items.delete(
      item.id,
      userId: userId,
      forceDelete: true,
      deviceId: deviceId,
    );
  }
  return children.length;
}

/// `DELETE /checklists/{id}` and the rest of `/checklists/{id}`: the
/// generic API, and a delete that went through tombstones the checklist's
/// items too.
Future<Response> checklistEntity(RequestContext context, String id) async {
  final response = await caseApi(
    context,
    'checklists',
  ).entity(context.request, id);
  if (context.request.method == HttpMethod.delete &&
      response.statusCode == 204) {
    tombstoneChecklistItems(
      context.read<CaseRecords>(),
      userId: context.read<AuthenticatedUser>().id,
      checklistId: pathId(id)!,
      deviceId: deviceOf(context.request),
    );
  }
  return response;
}

/// `POST /batch` — body: `{"ops": [{"opId": "…", "kind": "readings",
/// "id": "…", "type": "upsert" | "delete", "payload": {…},
/// "baseUpdatedAt"?: "…"}]}`, what `RestTransport(enableBatch: true)`
/// sends.
///
/// Many writes of the generic kinds ([caseKinds]) in one request, each
/// answered on its own — `{"results": [{"opId": "…", "statusCode": 200,
/// "data": {…}}, …]}` — so one refused operation is refused alone: the
/// version check answers `409` with the server's record (`error.current`),
/// a write the record's checks refuse `400`, an armed `fail_writes` the
/// operation it names. Each operation's `opId` is its idempotency key.
///
/// An armed `POST /simulate/throttle` answers the whole request: `429` with
/// `Retry-After`, nothing applied.
Future<Response> batch(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }
  final user = context.read<AuthenticatedUser>().id;
  final simulations = context.read<SimulationService>();
  final records = context.read<CaseRecords>();
  final List<Map<String, dynamic>> ops;
  try {
    final body = jsonDecode(await context.request.body());
    ops = [
      for (final op in (body as Map<String, dynamic>)['ops'] as List)
        (op as Map).cast<String, dynamic>(),
    ];
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'The body must be {"ops": [...]}'},
    );
  }

  final wait = simulations.takeThrottle(
    user: user,
    kinds: {for (final op in ops) '${op['kind']}'},
  );
  if (wait != null) {
    return Response.json(
      statusCode: 429,
      headers: {'Retry-After': '$wait'},
      body: {'error': 'Too many requests: try again in $wait s'},
    );
  }

  final device = deviceOf(context.request);
  return Response.json(
    body: {
      'results': [
        for (final op in ops)
          _apply(
            op,
            user: user,
            device: device,
            records: records,
            simulations: simulations,
          ),
      ],
    },
  );
}

Map<String, Object?> _apply(
  Map<String, dynamic> op, {
  required String user,
  required String? device,
  required CaseRecords records,
  required SimulationService simulations,
}) {
  final opId = op['opId'];
  final kind = op['kind'];
  final id = op['id'];
  Map<String, Object?> answer(int status, [Map<String, Object?>? error]) => {
    'opId': opId,
    'statusCode': status,
    'error': ?error,
  };
  if (opId is! String || kind is! String || id is! String) {
    return answer(400, {'error': 'opId, kind and id are required'});
  }
  final repository = records[kind];
  if (repository == null) {
    return answer(404, {'error': 'No such kind in a batch: $kind'});
  }
  final failure = simulations.takeWriteFailure(user: user, entityId: id);
  if (failure != null) return answer(failure, {'error': 'simulated $failure'});

  final base = DateTime.tryParse('${op['baseUpdatedAt']}');
  final OperationResult<CaseRecord> result;
  switch (op['type']) {
    case 'upsert':
      final payload = op['payload'];
      if (payload is! Map) return answer(400, {'error': 'payload is required'});
      try {
        result = repository.update(
          id,
          parseCaseRecord(kind, id, user, {
            ...payload.cast<String, dynamic>(),
            'device_id': device ?? payload['device_id'],
          }, serverNow()),
          baseUpdatedAt: base,
          idempotencyKey: opId,
        );
      } on InvalidRecord catch (e) {
        return answer(400, {'error': e.message});
      }
    case 'delete':
      result = repository.delete(
        id,
        userId: user,
        baseUpdatedAt: base,
        idempotencyKey: opId,
        deviceId: device,
      );
      if (result is OperationSuccess<CaseRecord> && kind == 'checklists') {
        tombstoneChecklistItems(
          records,
          userId: user,
          checklistId: id,
          deviceId: device,
        );
      }
    default:
      return answer(400, {'error': 'type must be upsert or delete'});
  }
  return switch (result) {
    OperationSuccess<CaseRecord>(:final record) => {
      'opId': opId,
      'statusCode': 200,
      'data': ?record?.toJson(),
    },
    OperationConflict<CaseRecord>(:final current) => answer(409, {
      'error': 'conflict',
      'current': current.toJson(),
    }),
    OperationNotFound<CaseRecord>() => answer(404, {'error': 'Not found'}),
  };
}
