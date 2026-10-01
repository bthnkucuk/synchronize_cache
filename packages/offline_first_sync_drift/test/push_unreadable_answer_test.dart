// A push the server accepted (`2xx`) whose answer names the row but is not a
// row this app can read — `fromJson` throws on it — used to fail the batch's
// transaction: the acknowledgement rolled back with the write-back, the whole
// push failed, and the operation the server had applied was sent again at
// every sync, failing the same way (REVIEW_FINDINGS, the REST agent's
// suggestion for the core). The server has the operation: it is acknowledged
// with the rest of the batch, and the row that could not be written back is
// reported and counted, the way the `skipConflictingOps` restore reports one.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

/// Answers every pushed op with the row [answers] holds for its id.
class _AnsweringTransport extends MockTransport {
  final answers = <String, Map<String, Object?>>{};

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    pushedOps.addAll(ops);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: PushSuccess(serverData: answers[op.id]),
          ),
      ],
    );
  }
}

void main() {
  late TestDatabase db;
  late _AnsweringTransport transport;

  setUp(() {
    db = TestDatabase();
    transport = _AnsweringTransport();
  });

  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: 'test_item',
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  Future<SyncEngine<TestDatabase>> engine() async {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [table()],
    );
    addTearDown(engine.dispose);
    await engine.sync(); // the first sync: a full resync of nothing
    return engine;
  }

  Future<void> create(String id, String name) => db
      .syncWriter(coalesce: false)
      .forTable(table())
      .insertAndEnqueue(
        TestItem(id: id, updatedAt: DateTime.utc(2026, 5), name: name),
      );

  test('the operation is acknowledged, the row reported and counted', () async {
    final e = await engine();
    final errors = <SyncErrorEvent>[];
    e.events.listen((event) {
      if (event is SyncErrorEvent) errors.add(event);
    });
    await create('a', 'mine');
    await create('b', 'also mine');
    // `a`'s answer has no `name`: not a row TestItem.fromJson reads.
    transport.answers['a'] = {
      'id': 'a',
      'updated_at': '2026-06-01T10:00:00.000Z',
    };
    transport.answers['b'] = {
      'id': 'b',
      'name': 'as the server has it',
      'updated_at': '2026-06-01T10:00:01.000Z',
      'deleted_at': null,
    };

    final stats = await e.sync(pullKinds: const {});

    expect(stats.pushed, 2);
    expect(stats.errors, 1);
    expect(await db.takeOutbox(), isEmpty, reason: 'the server has both');
    final rows = {
      for (final row in await db.select(db.testItems).get()) row.id: row.name,
    };
    expect(rows, {'a': 'mine', 'b': 'as the server has it'});
    final error = errors.single;
    expect(error.error, isA<ParseException>());
    expect(error.kind, 'test_item');
    expect(error.runId, isNotNull);
    expect(error.error.toString(), contains('a'));

    // The next sync sends nothing again.
    final calls = transport.pushCallCount;
    final next = await e.sync(pullKinds: const {});
    expect(next.pushed, 0);
    expect(transport.pushCallCount, calls);
  });

  test('an edit queued behind it is still based on the version the answer '
      'named', () async {
    final e = await engine();
    await create('a', 'mine');
    transport.answers['a'] = {
      'id': 'a',
      'updated_at': '2026-06-01T10:00:00.000Z',
    };
    // Queued while the first is on its way: it waits for the next pass.
    await db.enqueue(
      UpsertOp(
        opId: 'second',
        kind: 'test_item',
        id: 'a',
        localTimestamp: DateTime.utc(2026, 5, 2),
        payloadJson: const {
          'id': 'a',
          'name': 'second edit',
          'updated_at': '2026-05-01T00:00:00.000Z',
        },
        baseUpdatedAt: DateTime.utc(2026, 5),
        changedFields: const {'name'},
      ),
    );

    await e.sync(pullKinds: const {});

    final second = transport.pushedOps.whereType<UpsertOp>().last;
    expect(second.opId, 'second');
    expect(second.baseUpdatedAt, DateTime.utc(2026, 6, 1, 10));
  });
}
