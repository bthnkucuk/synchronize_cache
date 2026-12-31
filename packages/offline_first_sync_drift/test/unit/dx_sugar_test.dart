import 'dart:async';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  group('Op factories', () {
    test('UpsertOp.create generates opId and utc timestamp', () {
      final op = UpsertOp.create(
        kind: 'todos',
        id: '1',
        payloadJson: const {'title': 'x'},
      );

      expect(op.opId, isNotEmpty);
      expect(op.localTimestamp.isUtc, isTrue);
      expect(op.kind, 'todos');
      expect(op.id, '1');
      expect(op.payloadJson, {'title': 'x'});
    });

    test('DeleteOp.create generates opId and utc timestamp', () {
      final op = DeleteOp.create(kind: 'todos', id: '1');
      expect(op.opId, isNotEmpty);
      expect(op.localTimestamp.isUtc, isTrue);
      expect(op.kind, 'todos');
      expect(op.id, '1');
    });
  });

  group('ChangedFieldsTracker', () {
    test('tracks differences and returns null when empty', () {
      final t = ChangedFieldsTracker();
      expect(t.fieldsOrNull, isNull);

      final res = t.changed('title', from: 'a', to: 'b');
      expect(res, 'b');
      expect(t.fields, {'title'});
      expect(t.fieldsOrNull, {'title'});
    });

    test('ChangedFieldsDiff computes nested differences', () {
      final before = <String, Object?>{
        'title': 'old',
        'meta': {
          'a': 1,
          'b': [1, 2],
        },
        'updated_at': '2024-01-01T00:00:00Z',
      };
      final after = <String, Object?>{
        'title': 'new',
        'meta': {
          'a': 1,
          'b': [1, 2, 3],
        },
        'updated_at': '2024-01-02T00:00:00Z',
      };

      final diff = ChangedFieldsDiff.diffMaps(before, after);
      expect(diff, {'title', 'meta'});
      expect(diff.contains('updated_at'), isFalse);
    });
  });

  group('SyncWriter', () {
    test('insertAndEnqueue writes local row and outbox entry', () async {
      final db = TestDatabase();
      addTearDown(db.close);

      final table = SyncableTable<TestItem>(
        kind: 'test_items',
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => TestItemsCompanion.insert(
          updatedAt: e.updatedAt,
          deletedAt: Value(e.deletedAt),
          deletedAtLocal: Value(e.deletedAtLocal),
          id: e.id,
          name: e.name,
        ),
        getId: (e) => e.id,
      );

      final fixedNow = DateTime.utc(2024, 1, 1, 0, 0, 0);

      final writer = db
          .syncWriter(opIdFactory: () => 'op-fixed', clock: () => fixedNow)
          .forTable(table);

      final item = TestItem(id: 'id-1', updatedAt: fixedNow, name: 'Hello');

      await writer.insertAndEnqueue(item);

      final rows = await db.select(db.testItems).get();
      expect(rows, hasLength(1));
      expect(rows.first.id, 'id-1');

      final outbox = await db.outbox.take();
      expect(outbox, hasLength(1));
      final op = outbox.first as UpsertOp;
      expect(op.opId, 'op-fixed');
      expect(op.kind, 'test_items');
      expect(op.id, 'id-1');
      expect(op.localTimestamp, fixedNow);
    });

    test('replaceAndEnqueue stores changedFields', () async {
      final db = TestDatabase();
      addTearDown(db.close);

      final table = SyncableTable<TestItem>(
        kind: 'test_items',
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => TestItemsCompanion.insert(
          updatedAt: e.updatedAt,
          deletedAt: Value(e.deletedAt),
          deletedAtLocal: Value(e.deletedAtLocal),
          id: e.id,
          name: e.name,
        ),
        getId: (e) => e.id,
      );

      final fixedNow = DateTime.utc(2024, 1, 2, 0, 0, 0);
      final writer = db
          .syncWriter(opIdFactory: () => 'op-2', clock: () => fixedNow)
          .forTable(table);

      // Seed initial row.
      final base = DateTime.utc(2024, 1, 1, 0, 0, 0);
      final item = TestItem(id: 'id-1', updatedAt: base, name: 'A');
      await db
          .into(db.testItems)
          .insert(
            TestItemsCompanion.insert(
              updatedAt: item.updatedAt,
              deletedAt: Value(item.deletedAt),
              deletedAtLocal: Value(item.deletedAtLocal),
              id: item.id,
              name: item.name,
            ),
          );

      final updated = TestItem(id: 'id-1', updatedAt: fixedNow, name: 'B');
      await writer.replaceAndEnqueue(
        updated,
        baseUpdatedAt: base,
        changedFields: {'name'},
      );

      final outbox = await db.outbox.take();
      expect(outbox, hasLength(1));
      final op = outbox.first as UpsertOp;
      expect(op.changedFields, {'name'});
      expect(op.baseUpdatedAt, base);
    });

    test('replaceAndEnqueueDiff auto-computes changedFields', () async {
      final db = TestDatabase();
      addTearDown(db.close);

      final table = db.testItems.syncTable(
        kind: 'test_items',
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => TestItemsCompanion.insert(
          updatedAt: e.updatedAt,
          deletedAt: Value(e.deletedAt),
          deletedAtLocal: Value(e.deletedAtLocal),
          id: e.id,
          name: e.name,
        ),
        getId: (e) => e.id,
      );

      final base = DateTime.utc(2024, 1, 1, 0, 0, 0);
      final before = TestItem(id: 'id-1', updatedAt: base, name: 'A');
      await db
          .into(db.testItems)
          .insert(
            TestItemsCompanion.insert(
              updatedAt: before.updatedAt,
              deletedAt: Value(before.deletedAt),
              deletedAtLocal: Value(before.deletedAtLocal),
              id: before.id,
              name: before.name,
            ),
          );

      final after = TestItem(id: 'id-1', updatedAt: base, name: 'B');
      await db
          .syncWriter(opIdFactory: () => 'op-diff')
          .forTable(table)
          .replaceAndEnqueueDiff(
            before: before,
            after: after,
            baseUpdatedAt: base,
          );

      final outbox = await db.outbox.take();
      final op = outbox.single as UpsertOp;
      expect(op.changedFields, {'name'});
      expect(op.opId, 'op-diff');
    });

    test('replaceAndEnqueueDiff serializes each entity once', () async {
      final db = TestDatabase();
      addTearDown(db.close);

      // `toJson` is the app's code; it can be arbitrarily expensive.
      final serialized = <String>[];
      final table = db.testItems.syncTable(
        kind: 'test_items',
        fromJson: TestItem.fromJson,
        toJson: (e) {
          serialized.add(e.name);
          return e.toJson();
        },
        toInsertable: (e) => e.toInsertable(),
        getId: (e) => e.id,
      );

      final base = DateTime.utc(2024);
      final before = TestItem(id: 'id-1', updatedAt: base, name: 'A');
      await db.into(db.testItems).insert(before.toInsertable());

      await db
          .syncWriter()
          .forTable(table)
          .replaceAndEnqueueDiff(
            before: before,
            after: TestItem(id: 'id-1', updatedAt: base, name: 'B'),
            baseUpdatedAt: base,
          );

      expect(serialized..sort(), ['A', 'B']);
      final op = (await db.outbox.take()).single as UpsertOp;
      expect(op.payloadJson['name'], 'B');
      expect(op.changedFields, {'name'});
    });
  });

  group('syncTable sugar', () {
    test('uses actual table name when kind is omitted', () {
      final db = TestDatabase();
      addTearDown(db.close);

      final table = db.testItems.syncTable(
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => e.toInsertable(),
        getId: (e) => e.id,
      );

      expect(table.kind, 'test_items');
    });

    test('throws for empty kind', () {
      final db = TestDatabase();
      addTearDown(db.close);

      expect(
        () => db.testItems.syncTable(
          kind: '   ',
          fromJson: TestItem.fromJson,
          toJson: (e) => e.toJson(),
          toInsertable: (e) => e.toInsertable(),
          getId: (e) => e.id,
        ),
        throwsArgumentError,
      );
    });

    test(
      'db.enqueueRawJson and db.purgeOutboxWhere work without raw SQL',
      () async {
        final db = TestDatabase();
        addTearDown(db.close);
        final committed = <String>[];
        db.addOutboxCommittedListener(committed.add);

        await db.enqueueRawJson(
          kind: 'telemetry',
          id: 't-1',
          payloadJson: const {'id': 't-1', 'event': 'tap'},
        );
        expect(committed, ['telemetry']);
        expect(await db.outbox.take(kinds: const {'telemetry'}), hasLength(1));

        final deleted = await db.purgeOutboxWhere(
          'kind = ?',
          variables: [Variable.withString('telemetry')],
        );
        expect(deleted, 1);
        expect(await db.outbox.take(kinds: const {'telemetry'}), isEmpty);
        expect(() => db.purgeOutboxWhere('   '), throwsArgumentError);
      },
    );
  });

  group('SyncDatabaseMixin transaction / zone notification safety', () {
    UpsertOp op(String kind, String id) => UpsertOp.create(
      kind: kind,
      id: id,
      payloadJson: {'id': id, 'name': id},
    );

    test(
      'outer writeInTransaction rollback fires zero notifications',
      () async {
        final db = TestDatabase();
        addTearDown(db.close);
        final committed = <String>[];
        db.addOutboxCommittedListener(committed.add);

        await expectLater(
          db.writeInTransaction(() async {
            await db.outbox.enqueue(op('items', 'i-1'));
            throw StateError('rollback outer');
          }),
          throwsStateError,
        );

        expect(committed, isEmpty);
        expect(await db.outbox.take(), isEmpty);
      },
    );

    test('inner db.transaction SAVEPOINT rollback caught by outer '
        'writeInTransaction fires zero notifications for rolled-back ops while '
        'outer committed ops still notify', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      final committed = <String>[];
      db.addOutboxCommittedListener(committed.add);

      await db.writeInTransaction(() async {
        await db.outbox.enqueue(op('outer_kind', 'o-1'));
        try {
          await db.transaction(() async {
            await db.outbox.enqueue(op('rolled_back_kind', 'r-1'));
            throw StateError('abort savepoint');
          });
        } on StateError {
          // Expected savepoint rollback.
        }
        expect(committed, isEmpty);
      });

      expect(committed, ['outer_kind']);
      final queued = await db.outbox.take();
      expect(queued.map((o) => o.kind), ['outer_kind']);
    });

    test('outer db.transaction rollback wrapping outbox.enqueue and '
        'writer.insertAndEnqueue fires zero notifications', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      final committed = <String>[];
      db.addOutboxCommittedListener(committed.add);
      final table = db.testItems.syncTable(
        kind: 'test_items',
        fromJson: TestItem.fromJson,
        toJson: (e) => e.toJson(),
        toInsertable: (e) => e.toInsertable(),
        getId: (e) => e.id,
      );
      final writer = db.syncWriter().forTable(table);

      await expectLater(
        db.transaction(() async {
          await db.outbox.enqueue(op('raw_kind', 'r-1'));
          await writer.insertAndEnqueue(
            TestItem(id: 't-1', name: 'A', updatedAt: DateTime.utc(2026)),
          );
          expect(committed, isEmpty);
          throw StateError('abort outer db.transaction');
        }),
        throwsStateError,
      );

      expect(committed, isEmpty);
      expect(await db.outbox.take(), isEmpty);
      expect(await db.select(db.testItems).get(), isEmpty);
    });

    test('zone-escaped callback captured inside writeInTransaction still opens '
        'a real transaction and notifies after outer commit', () async {
      final db = TestDatabase();
      addTearDown(db.close);
      final committed = <String>[];
      db.addOutboxCommittedListener(committed.add);

      late Future<void> Function() escaped;
      final deferredTrigger = Completer<void>();
      late Future<void> deferredFuture;
      await db.writeInTransaction(() async {
        await db.outbox.enqueue(op('first_kind', '1'));
        // Capture the transaction zone before commit, plus a callback
        // registered inside the transaction zone that fires after commit.
        final capturedZone = Zone.current;
        escaped = () => capturedZone.run(
          () => db.writeInTransaction(() async {
            await db.outbox.enqueue(op('escaped_kind', '2'));
          }),
        );
        deferredFuture = deferredTrigger.future.then(
          (_) => db.writeInTransaction(() async {
            await db.outbox.enqueue(op('deferred_kind', '3'));
          }),
        );
      });

      expect(committed, ['first_kind']);
      await escaped();
      deferredTrigger.complete();
      await deferredFuture;
      expect(committed, ['first_kind', 'escaped_kind', 'deferred_kind']);
      expect((await db.outbox.take()).map((o) => o.kind), [
        'first_kind',
        'escaped_kind',
        'deferred_kind',
      ]);
    });
  });
}
