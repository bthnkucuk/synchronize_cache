import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/api/cases_api.dart';
import 'package:demo_backend/api/notes_api.dart';
import 'package:demo_backend/api/sync_api.dart';
import 'package:demo_backend/api/todos_api.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/models/sync_record.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/sync_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/utils/server_clock.dart';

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
/// Many writes of any kind — `todos`, `notes` and the generic ones
/// ([caseKinds]) — in one request, each answered on its own —
/// `{"results": [{"opId": "…", "statusCode": 200, "data": {…}}, …]}` — so
/// one refused operation is refused alone: the version check answers `409`
/// with the server's record (`error.current`), a write the record's checks
/// refuse `400`, an armed `fail_writes` the operation it names. Each
/// operation's `opId` is its idempotency key. An app with
/// `RestTransport(enableBatch: true)` sends every kind it syncs here.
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
  final todos = context.read<TodoRepository>();
  final notes = context.read<NoteRepository>();
  return Response.json(
    body: {
      'results': [
        for (final op in ops)
          _apply(
            op,
            user: user,
            device: device,
            todos: todos,
            notes: notes,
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
  required TodoRepository todos,
  required NoteRepository notes,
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
  final known = kind == 'todos' || kind == 'notes' || records[kind] != null;
  if (!known) return answer(404, {'error': 'No such kind in a batch: $kind'});
  final failure = simulations.takeWriteFailure(user: user, entityId: id);
  if (failure != null) return answer(failure, {'error': 'simulated $failure'});

  final generic = records[kind];
  final OperationResult<SyncRecord> result;
  try {
    final base = readBase(op['baseUpdatedAt'], name: 'baseUpdatedAt');
    if (kind == 'todos') {
      result = _write(
        todos,
        op,
        id: id,
        opId: opId,
        user: user,
        device: device,
        base: base,
        parse: (json, now) => parseTodo(id, user, json, now),
      );
    } else if (kind == 'notes') {
      result = _write(
        notes,
        op,
        id: id,
        opId: opId,
        user: user,
        device: device,
        base: base,
        parse: (json, now) => parseNote(
          id,
          user,
          json,
          now,
          current: notes.find(id, userId: user),
        ),
      );
    } else {
      result = _write(
        generic!,
        op,
        id: id,
        opId: opId,
        user: user,
        device: device,
        base: base,
        parse: (json, now) => parseCaseRecord(kind, id, user, json, now),
      );
    }
  } on _BadType catch (e) {
    return answer(400, {'error': e.message});
  } on InvalidRecord catch (e) {
    return answer(400, {'error': e.message});
  }
  if (kind == 'checklists' &&
      op['type'] == 'delete' &&
      result is OperationSuccess<SyncRecord>) {
    tombstoneChecklistItems(
      records,
      userId: user,
      checklistId: id,
      deviceId: device,
    );
  }
  return switch (result) {
    OperationSuccess<SyncRecord>(:final record) => {
      'opId': opId,
      'statusCode': 200,
      'data': ?record?.toJson(),
    },
    OperationConflict<SyncRecord>(:final current) => answer(409, {
      'error': 'conflict',
      'current': current.toJson(),
    }),
    OperationNotFound<SyncRecord>() => answer(404, {'error': 'Not found'}),
  };
}

/// One operation of a batch against [repository]: an upsert parsed with
/// [parse] and checked against [base], or a delete.
OperationResult<T> _write<T extends SyncRecord>(
  SyncRepository<T> repository,
  Map<String, dynamic> op, {
  required String id,
  required String opId,
  required String user,
  required String? device,
  required DateTime? base,
  required T Function(Map<String, dynamic> json, DateTime now) parse,
}) {
  switch (op['type']) {
    case 'upsert':
      final payload = op['payload'];
      if (payload is! Map) throw const _BadType('payload is required');
      return repository.update(
        id,
        parse({
          ...payload.cast<String, dynamic>(),
          'device_id': device ?? payload['device_id'],
        }, serverNow()),
        baseUpdatedAt: base,
        idempotencyKey: opId,
      );
    case 'delete':
      return repository.delete(
        id,
        userId: user,
        baseUpdatedAt: base,
        idempotencyKey: opId,
        deviceId: device,
      );
    default:
      throw const _BadType('type must be upsert or delete');
  }
}

/// An operation whose type or payload is not one the batch takes.
final class _BadType implements Exception {
  const _BadType(this.message);
  final String message;
}
