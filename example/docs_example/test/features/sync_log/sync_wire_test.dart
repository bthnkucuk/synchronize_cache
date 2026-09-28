import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// `SyncWire`: the sync's requests marked with the device they come from,
/// and told to the sync log — what was sent and answered, and the rows a
/// pulled page is stored over — without ever failing one.
void main() {
  late AppDatabase db;
  late List<http.Request> sent;
  final backend = Uri.parse('http://backend.test');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    sent = [];
  });
  tearDown(() => db.close());

  SyncWire wire(
    http.Response Function(http.Request request) answer, {
    void Function(WireFact fact)? onFact,
  }) => SyncWire(
    backendUrl: backend,
    kinds: const {'todos'},
    inner: MockClient((request) async {
      sent.add(request);
      return answer(request);
    }),
    device: 'A',
    reads: SyncWireReads(db, {'todos': rowReaderOf(db, todoSyncTable(db))}),
    onFact: onFact,
  );

  test('every request says the device it comes from; one of the sync is told, '
      'others go through untold', () async {
    final facts = <WireFact>[];
    final client = wire(
      (request) => http.Response(jsonEncode({'items': <Object>[]}), 200),
      onFact: facts.add,
    );

    await client.get(backend.replace(path: '/todos'));
    await client.get(backend.replace(path: '/auth/me'));

    expect(sent.map((request) => request.headers['X-Device-Id']), ['A', 'A']);
    expect(facts, hasLength(1));
    expect(facts.single, isA<PullFact>());
  });

  test('a pulled page is told with the rows it is stored over', () async {
    final updatedAt = DateTime.utc(2026, 9, 28, 12);
    await db
        .into(db.todos)
        .insert(
          Todo(
            id: 't1',
            title: 'Buy milk',
            updatedAt: updatedAt,
          ).toInsertable(),
        );
    final facts = <WireFact>[];
    final client = wire(
      (request) => http.Response(
        jsonEncode({
          'items': [
            {
              'id': 't1',
              'title': 'Buy oat milk',
              'updated_at': '2026-09-28T12:00:05.000Z',
              'device_id': 'B',
            },
            {
              'id': 't2',
              'title': 'New',
              'updated_at': '2026-09-28T12:00:06.000Z',
            },
          ],
        }),
        200,
      ),
      onFact: facts.add,
    );

    final response = await client.get(backend.replace(path: '/todos'));

    // The body is still there for the engine.
    expect((jsonDecode(response.body) as Map)['items'], hasLength(2));
    final page = facts.single as PullFact;
    expect(page.count, 2);
    expect(page.rows.first.before?['title'], 'Buy milk');
    expect(page.rows.first.row['device_id'], 'B');
    expect(page.rows.last.before, isNull);
  });

  test('a push is told with what was sent, its base and the answer', () async {
    final facts = <WireFact>[];
    final client = wire(
      (request) => http.Response(
        jsonEncode({
          'error': 'conflict',
          'current': {'id': 't1', 'title': 'Theirs'},
        }),
        409,
      ),
      onFact: facts.add,
    );

    await client.put(
      backend.replace(path: '/todos/t1'),
      headers: {'X-Idempotency-Key': 'op-1'},
      body: jsonEncode({
        'id': 't1',
        'title': 'Mine',
        '_baseUpdatedAt': '2026-09-28T12:00:00.000Z',
      }),
    );

    final push = facts.single as PushFact;
    expect(push.opId, 'op-1');
    expect(push.forced, isFalse);
    expect(push.sent, {'id': 't1', 'title': 'Mine'});
    expect(push.base, DateTime.utc(2026, 9, 28, 12));
    expect(push.status, 409);
    expect((push.response!['current'] as Map)['title'], 'Theirs');
  });

  test('a listener that throws never fails the request', () async {
    final client = wire(
      (request) => http.Response(jsonEncode({'items': <Object>[]}), 200),
      onFact: (_) => throw StateError('the log broke'),
    );

    final response = await client.get(backend.replace(path: '/todos'));

    expect(response.statusCode, 200);
  });
}
