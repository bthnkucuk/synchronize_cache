import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNotNull, isNull;

import '../fixtures/test_database.dart';

SyncableTable<TestItem> _table(TestDatabase db, String kind) =>
    SyncableTable<TestItem>(
      kind: kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );

void main() {
  late TestDatabase db;

  setUp(() {
    db = TestDatabase();
    addTearDown(db.close);
  });

  Future<void> write(String kind, String id) => db
      .syncWriter()
      .forTable(_table(db, kind))
      .insertAndEnqueue(
        TestItem(id: id, updatedAt: DateTime.utc(2026, 9, 29), name: id),
      );

  group('outbox-committed listeners', () {
    test('every listener hears every committed write, in the order they '
        'were added', () async {
      final heard = <String>[];
      void first(String kind) => heard.add('first:$kind');
      void second(String kind) => heard.add('second:$kind');
      db
        ..addOutboxCommittedListener(first)
        ..addOutboxCommittedListener(second);

      await write('a', '1');
      db.removeOutboxCommittedListener(first);
      await write('b', '2');

      expect(heard, ['first:a', 'second:a', 'second:b']);
    });

    test('a listener that throws does not keep the others from hearing; its '
        'error reaches the writer after the commit', () async {
      final heard = <String>[];
      db
        ..addOutboxCommittedListener((_) => throw StateError('listener'))
        ..addOutboxCommittedListener(heard.add);

      await expectLater(write('a', '1'), throwsA(isA<StateError>()));

      expect(heard, ['a']);
      expect((await db.getOutboxEntries()).single.kind, 'a');
    });

    test('removing a listener that was never added does nothing', () {
      expect(() => db.removeOutboxCommittedListener((_) {}), returnsNormally);
    });

    test('the deprecated single hook is called too, and an engine no longer '
        'takes it over', () async {
      final heard = <String>[];
      // ignore: deprecated_member_use_from_same_package
      db.onOutboxCommitted = heard.add;
      final engine = SyncEngine(
        db: db,
        transport: MockTransport(),
        tables: [_table(db, 'a')],
        config: const SyncConfig(pushOnEnqueue: true),
      );

      await write('a', '1');
      engine.dispose();
      await write('a', '2');

      expect(heard, ['a', 'a']);
      // ignore: deprecated_member_use_from_same_package
      expect(db.onOutboxCommitted, isNot(equals(null)));
    });
  });

  group('SyncEngine.kinds', () {
    test('are the kinds of its tables', () {
      final engine = SyncEngine(
        db: db,
        transport: MockTransport(),
        tables: [_table(db, 'a'), _table(db, 'b')],
      );
      addTearDown(engine.dispose);

      expect(engine.kinds, {'a', 'b'});
      expect(() => engine.kinds.add('c'), throwsUnsupportedError);
    });
  });

  group('PushService.pushAll', () {
    PushService service(MockTransport transport) {
      final events = StreamController<SyncEvent>.broadcast();
      addTearDown(events.close);
      final tables = <String, SyncableTable<dynamic>>{'a': _table(db, 'a')};
      return PushService(
        db: db,
        outbox: OutboxService(db),
        transport: transport,
        conflictService: ConflictService<TestDatabase>(
          db: db,
          transport: transport,
          tables: tables,
          config: const SyncConfig(),
          tableConflictConfigs: const {},
          events: events,
        ),
        tables: tables,
        config: const SyncConfig(),
        events: events,
      );
    }

    UpsertOp op(String kind, String id) => UpsertOp(
      opId: 'op-$kind-$id',
      kind: kind,
      id: id,
      localTimestamp: DateTime.utc(2026, 9, 29),
      payloadJson: {
        'id': id,
        'name': id,
        'updated_at': '2026-09-29T00:00:00.000Z',
      },
    );

    test('pushes the kinds it has tables for, and leaves the rest', () async {
      final transport = MockTransport();
      await db.enqueue(op('a', '1'));
      await db.enqueue(op('b', '2'));

      final stats = await service(transport).pushAll();

      expect(stats.pushed, 1);
      expect([for (final op in transport.pushedOps) op.kind], ['a']);
      expect([for (final op in await db.takeOutbox()) op.kind], ['b']);
    });

    test(
      'a kind it has no table for, named on purpose, is a mistake',
      () async {
        final transport = MockTransport();
        await db.enqueue(op('b', '2'));

        await expectLater(
          service(transport).pushAll(kinds: const {'a', 'b'}),
          throwsA(
            isA<ArgumentError>().having(
              (error) => '${error.message}',
              'message',
              allOf(contains('no table for: b'), contains('It syncs a')),
            ),
          ),
        );
        expect(transport.pushCallCount, 0);
      },
    );
  });
}
