// The outbox as an app shows it, one entry per queued operation: what it
// is, how far it got — read with the package's own timestamp codec, so that
// an app no longer reads `sync_outbox` and `sync_outbox_meta` itself.
import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';
const _otherKind = 'other_item';

void main() {
  late TestDatabase db;
  late SyncEngine<TestDatabase> engine;

  SyncableTable<TestItem> table(String kind) => SyncableTable<TestItem>(
    kind: kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  setUp(() {
    db = TestDatabase();
    engine = SyncEngine<TestDatabase>(
      db: db,
      transport: MockTransport(),
      tables: [table(_kind), table(_otherKind)],
      config: const SyncConfig(maxOutboxTryCount: 3),
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  final base = DateTime.utc(2026, 5, 1, 12, 0, 0, 0, 123);

  test('an entry says what the operation is and how far it got', () async {
    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'a',
        opId: 'edit',
        payloadJson: const {'id': 'a', 'name': 'x'},
        baseUpdatedAt: base,
        changedFields: const {'name'},
        localTimestamp: DateTime.utc(2026, 5, 1, 13),
      ),
    );
    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'b',
        opId: 'create',
        payloadJson: const {'id': 'b', 'name': 'y'},
        localTimestamp: DateTime.utc(2026, 5, 1, 13, 1),
      ),
    );
    await db.enqueue(
      DeleteOp.create(
        kind: _kind,
        id: 'c',
        opId: 'delete',
        baseUpdatedAt: base,
        localTimestamp: DateTime.utc(2026, 5, 1, 13, 2),
      ),
    );
    await db.recordOutboxFailures(
      {'edit': 'HTTP 500'},
      triedAt: DateTime.utc(2026, 5, 1, 14),
      countAttempts: false,
    );
    await db.recordOutboxFailures({'delete': 'HTTP 422'});
    await db.recordOutboxFailures({'delete': 'HTTP 422'});
    await db.recordOutboxFailures({'delete': 'HTTP 422'});

    final entries = await engine.getOutboxEntries();

    expect(entries.map((e) => e.opId), ['edit', 'create', 'delete']);
    final edit = entries[0];
    expect(edit.kind, _kind);
    expect(edit.entityId, 'a');
    expect(edit.operationType, OpType.upsert);
    expect(edit.isDelete, isFalse);
    expect(edit.isCreate, isFalse);
    expect(edit.queuedAt, DateTime.utc(2026, 5, 1, 13));
    expect(edit.baseUpdatedAt, base, reason: 'microseconds and all');
    expect(edit.changedFields, {'name'});
    expect(edit.tryCount, 0);
    expect(edit.lastError, 'HTTP 500');
    expect(edit.lastTriedAt, DateTime.utc(2026, 5, 1, 14));
    expect(edit.stuck, isFalse);
    expect(edit.nextAttemptAt, isNull);

    final create = entries[1];
    expect(create.isCreate, isTrue);
    expect(create.baseUpdatedAt, isNull);
    expect(create.changedFields, isNull);
    expect(create.lastError, isNull);
    expect(create.lastTriedAt, isNull);

    final delete = entries[2];
    expect(delete.operationType, OpType.delete);
    expect(delete.isDelete, isTrue);
    expect(delete.isCreate, isFalse);
    expect(delete.tryCount, 3);
    expect(delete.stuck, isTrue, reason: 'maxOutboxTryCount is 3');
    expect(delete.lastError, 'HTTP 422');
  });

  test('a base stored in milliseconds by an older version reads back '
      'right', () async {
    final legacy = DateTime.utc(2026, 5, 1, 12, 0, 0, 7);
    await db.customStatement(
      'INSERT INTO sync_outbox '
      '(op_id, kind, entity_id, op, payload, ts, try_count, base_updated_at) '
      "VALUES ('legacy', '$_kind', 'a', 'upsert', '{}', ?, 0, ?)",
      [legacy.millisecondsSinceEpoch, legacy.millisecondsSinceEpoch],
    );

    final entry = (await engine.getOutboxEntries()).single;

    expect(entry.baseUpdatedAt, legacy);
    expect(entry.queuedAt, legacy);
  });

  test('narrowed to kinds and to ids', () async {
    for (final (kind, id) in [(_kind, 'a'), (_kind, 'b'), (_otherKind, 'a')]) {
      await db.enqueue(
        UpsertOp.create(
          kind: kind,
          id: id,
          opId: '$kind/$id',
          payloadJson: {'id': id},
        ),
      );
    }

    Future<List<String>> ids({Set<String>? kinds, Set<String>? ids}) async => [
      for (final e in await engine.getOutboxEntries(kinds: kinds, ids: ids))
        e.opId,
    ];

    expect(await ids(kinds: {_kind}), ['$_kind/a', '$_kind/b']);
    expect(await ids(ids: {'a'}), ['$_kind/a', '$_otherKind/a']);
    expect(await ids(kinds: {_otherKind}, ids: {'a'}), ['$_otherKind/a']);
    expect(await ids(kinds: const {}), isEmpty);
    expect(await ids(ids: const {}), isEmpty);
  });

  test('watching one row follows its operations until they are '
      'gone', () async {
    final seen = <List<String>>[];
    final sub = engine
        .watchOutboxEntry(_kind, 'a')
        .listen((entries) => seen.add([for (final e in entries) e.opId]));
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'a',
        opId: 'first',
        payloadJson: const {'id': 'a'},
      ),
    );
    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'b',
        opId: 'elsewhere',
        payloadJson: const {'id': 'b'},
      ),
    );
    await pumpEventQueue();
    await db.recordOutboxFailures({'first': 'boom'});
    await pumpEventQueue();
    final failed = seen.length;
    await db.ackOutbox(['first']);
    await pumpEventQueue();

    expect(seen.first, isEmpty);
    expect(seen, anyElement(equals(['first'])));
    expect(seen.length, greaterThan(failed), reason: 'the failure was seen');
    expect(seen.last, isEmpty);
    expect(seen.expand((ids) => ids), isNot(contains('elsewhere')));
  });

  test('watching every entry sees a failure being recorded', () async {
    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'a',
        opId: 'first',
        payloadJson: const {'id': 'a'},
      ),
    );
    final latest = <OutboxEntry>[];
    final sub = engine.watchOutboxEntries().listen((entries) {
      latest
        ..clear()
        ..addAll(entries);
    });
    addTearDown(sub.cancel);
    await pumpEventQueue();
    expect(latest.single.lastError, isNull);

    await db.recordOutboxFailures({'first': 'boom'});
    await pumpEventQueue();

    expect(latest.single.lastError, 'boom');
    expect(latest.single.tryCount, 1);
  });
}
