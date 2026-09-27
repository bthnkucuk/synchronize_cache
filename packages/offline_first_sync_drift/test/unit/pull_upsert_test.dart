// How a pulled row is written: as an upsert of the row that is there, never
// as `INSERT OR REPLACE` — which deletes the row and writes a new one, and
// takes the row's local child rows with it once `PRAGMA foreign_keys` is on.
// And a row the database refuses is reported with its id.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late MockTransport transport;
  late SyncableTable<TestItem> table;

  setUp(() {
    db = TestDatabase();
    transport = MockTransport();
    table = SyncableTable<TestItem>(
      kind: _kind,
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    );
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({SyncConfig config = const SyncConfig()}) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [table],
      config: config,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Map<String, Object?> serverRow(
    String id,
    String name, {
    String updatedAt = '2026-05-01T12:00:00.000Z',
  }) => {'id': id, 'name': name, 'updated_at': updatedAt, 'deleted_at': null};

  test(
    'a pulled update keeps the local child rows of the row it updates',
    () async {
      // What an app with relations has: a child table that goes with its
      // parent, and the pragma that makes SQLite enforce it.
      await db.customStatement('PRAGMA foreign_keys = ON');
      await db.customStatement(
        'CREATE TABLE test_item_tags (tag TEXT NOT NULL, item_id TEXT NOT NULL '
        'REFERENCES test_items(id) ON DELETE CASCADE)',
      );
      transport.pullResponses.add(serverRow('a', 'first'));
      await engine().sync(pushKinds: const {});
      await db.customStatement(
        "INSERT INTO test_item_tags (tag, item_id) VALUES ('urgent', 'a')",
      );

      transport.pullResponses
        ..clear()
        ..add(serverRow('a', 'second', updatedAt: '2026-05-01T12:00:01.000Z'));
      await engine().sync(pushKinds: const {});

      expect((await db.select(db.testItems).get()).single.name, 'second');
      final tags = await db
          .customSelect('SELECT tag FROM test_item_tags')
          .get();
      expect(
        tags.map((row) => row.read<String>('tag')),
        equals(['urgent']),
        reason:
            'REPLACE deletes the row and writes a new one, and the delete '
            'cascades into the child table',
      );
    },
  );

  test('a row the database refuses is reported with its id', () async {
    await db.customStatement(
      'CREATE UNIQUE INDEX test_items_name ON test_items (name)',
    );
    final e = engine(config: const SyncConfig(skipInvalidPulledRows: true));
    final errors = <SyncErrorEvent>[];
    e.events.listen((event) {
      if (event is SyncErrorEvent) errors.add(event);
    });
    transport.pullResponses.addAll([
      serverRow('a', 'same'),
      serverRow('b', 'same', updatedAt: '2026-05-01T12:00:01.000Z'),
    ]);

    await e.sync(pushKinds: const {});

    expect((await db.select(db.testItems).get()).map((i) => i.id), ['a']);
    expect(errors, hasLength(1));
    expect(
      errors.single.error.toString(),
      allOf(contains('(id b)'), contains('could not be stored')),
      reason: 'the row the batch stumbled on is named, not just counted',
    );
  });
}
