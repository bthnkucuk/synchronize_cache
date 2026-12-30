// How a pulled row is written: as an upsert of the row that is there, never
// as `INSERT OR REPLACE` — which deletes the row and writes a new one, and
// takes the row's local child rows with it once `PRAGMA foreign_keys` is on.
// Also covers foreign-key-safe full resync clearing/pulling and soft-delete
// query helpers.
import 'package:drift/drift.dart' show Value;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';
const _scopedKind = 'scoped_item';
const _cardKind = 'card';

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
    final syncEngine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [table],
      config: config,
    );
    addTearDown(syncEngine.dispose);
    return syncEngine;
  }

  SyncableTable<ScopedItem> scopedTable() => SyncableTable<ScopedItem>(
    kind: _scopedKind,
    table: db.scopedItems,
    fromJson: ScopedItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  SyncableTable<Card> cardTable() => SyncableTable<Card>(
    kind: _cardKind,
    table: db.cards,
    fromJson: Card.fromJson,
    toJson: (card) => card.toJson(),
    toInsertable: (card) => card.toInsertable(),
    getId: (card) => card.id,
    getUpdatedAt: (card) => card.updatedAt,
  );

  Map<String, Object?> serverRow(
    String id,
    String name, {
    String updatedAt = '2026-05-01T12:00:00.000Z',
  }) => {'id': id, 'name': name, 'updated_at': updatedAt, 'deleted_at': null};

  Map<String, Object?> scopedRow(
    String userId,
    String id,
    String name, {
    String updatedAt = '2026-05-01T12:00:00.000Z',
  }) => {
    'user_id': userId,
    'id': id,
    'name': name,
    'updated_at': updatedAt,
    'deleted_at': null,
  };

  Map<String, Object?> cardRow(
    String id,
    String title, {
    String updatedAt = '2026-05-01T12:00:00.000Z',
  }) => {
    'id': id,
    'title': title,
    'body': 'body-$id',
    'updated_at': updatedAt,
    'deleted_at': null,
  };

  Future<void> recreateScopedWithFk({String onDelete = ''}) async {
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement('DROP TABLE scoped_items');
    final clause = onDelete.isEmpty ? '' : ' ON DELETE $onDelete';
    await db.customStatement(
      'CREATE TABLE scoped_items ('
      'updated_at INTEGER NOT NULL, '
      'deleted_at INTEGER NULL, '
      'deleted_at_local INTEGER NULL, '
      'user_id TEXT NOT NULL REFERENCES test_items(id)$clause, '
      'id TEXT NOT NULL, '
      'name TEXT NOT NULL, '
      'PRIMARY KEY (user_id, id))',
    );
  }

  Future<void> recreateCardsWithSelfFk({required String onDelete}) async {
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement('DROP TABLE cards');
    await db.customStatement(
      'CREATE TABLE cards ('
      'updated_at INTEGER NOT NULL, '
      'deleted_at INTEGER NULL, '
      'deleted_at_local INTEGER NULL, '
      'id TEXT NOT NULL PRIMARY KEY, '
      'title TEXT NOT NULL, '
      'body TEXT NOT NULL, '
      'parent_id TEXT NULL REFERENCES cards(id) ON DELETE $onDelete)',
    );
  }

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
    final syncEngine = engine(
      config: const SyncConfig(skipInvalidPulledRows: true),
    );
    final errors = <SyncErrorEvent>[];
    syncEngine.events.listen((event) {
      if (event is SyncErrorEvent) errors.add(event);
    });
    transport.pullResponses.addAll([
      serverRow('a', 'same'),
      serverRow('b', 'same', updatedAt: '2026-05-01T12:00:01.000Z'),
    ]);

    await syncEngine.sync(pushKinds: const {});

    expect((await db.select(db.testItems).get()).map((item) => item.id), ['a']);
    expect(errors, hasLength(1));
    expect(
      errors.single.error.toString(),
      allOf(contains('(id b)'), contains('could not be stored')),
      reason: 'the row the batch stumbled on is named, not just counted',
    );
  });

  group('foreign-key-safe fullResync', () {
    const t0 = '2026-05-01T12:00:00.000Z';
    const t5 = '2026-05-01T12:00:05.000Z';

    SyncEngine<TestDatabase> startEngine(
      _ByKindTransport byKind,
      List<SyncableTable<dynamic>> tables, {
      SyncConfig config = const SyncConfig(),
    }) {
      final syncEngine = SyncEngine<TestDatabase>(
        db: db,
        transport: byKind,
        tables: tables,
        config: config,
      );
      addTearDown(syncEngine.dispose);
      return syncEngine;
    }

    Future<void> markStuck(String kind, String id) async {
      await db.enqueue(
        UpsertOp(
          opId: 'stuck-$id',
          kind: kind,
          id: id,
          localTimestamp: DateTime.utc(2026, 5, 1, 12, 0, 2),
          payloadJson: {'id': id, 'updated_at': t0},
        ),
      );
      await db.customStatement('UPDATE sync_outbox SET try_count = 5');
    }

    test('orders pull parent-first and clear child-first regardless of '
        'registration order', () async {
      await recreateScopedWithFk();
      final byKind = _ByKindTransport({
        _kind: [serverRow('u1', 'Alice', updatedAt: t0)],
        _scopedKind: [scopedRow('u1', 'w1', 'Wallet', updatedAt: t0)],
      });
      final syncEngine = startEngine(byKind, [scopedTable(), table]);

      await syncEngine.sync(pushKinds: const {});
      expect(byKind.pulledKinds, [_kind, _scopedKind]);

      byKind.pages[_kind] = [serverRow('u1', 'Alice v2', updatedAt: t5)];
      byKind.pages[_scopedKind] = [scopedRow('u1', 'w2', 'New', updatedAt: t5)];
      await syncEngine.fullResync(clearData: true);

      expect((await db.select(db.testItems).get()).single.name, 'Alice v2');
      expect((await db.select(db.scopedItems).get()).map((row) => row.id), [
        'w2',
      ]);
    });

    for (final onDelete in ['', 'CASCADE']) {
      test('preserves stuck child and its synced parent under '
          '${onDelete.isEmpty ? 'NO ACTION' : onDelete}', () async {
        await recreateScopedWithFk(onDelete: onDelete);
        final byKind = _ByKindTransport({
          _kind: [serverRow('u1', 'Alice'), serverRow('u2', 'Bob')],
          _scopedKind: [
            scopedRow('u1', 'w1', 'Old'),
            scopedRow('u2', 'w2', 'Drop'),
          ],
        });
        final syncEngine = startEngine(byKind, [table, scopedTable()]);
        await syncEngine.sync(pushKinds: const {});

        await db.customStatement(
          "UPDATE scoped_items SET name = 'Unsynced' WHERE id = 'w1'",
        );
        await markStuck(_scopedKind, 'w1');

        byKind.pages[_kind] = [serverRow('u1', 'Alice v2', updatedAt: t5)];
        byKind.pages[_scopedKind] = [
          scopedRow('u1', 'w1', 'Server', updatedAt: t5),
        ];
        await syncEngine.fullResync(clearData: true);

        final parents = await db.select(db.testItems).get();
        final children = await db.select(db.scopedItems).get();
        expect(parents.map((row) => (row.id, row.name)), [('u1', 'Alice v2')]);
        expect(children.map((row) => (row.id, row.name)), [('w1', 'Unsynced')]);
      });
    }

    test('clears self-FK hierarchy under RESTRICT and preserves stuck '
        'child ancestors under CASCADE', () async {
      await recreateCardsWithSelfFk(onDelete: 'RESTRICT');
      final restrictTransport = _ByKindTransport({
        _cardKind: [
          cardRow('c1', 'Root'),
          cardRow('c2', 'Mid'),
          cardRow('c3', 'Leaf'),
        ],
      });
      final restrictEngine = startEngine(restrictTransport, [cardTable()]);
      await restrictEngine.sync(pushKinds: const {});
      await db.customStatement(
        "UPDATE cards SET parent_id = 'c1' WHERE id = 'c2'",
      );
      await db.customStatement(
        "UPDATE cards SET parent_id = 'c2' WHERE id = 'c3'",
      );

      restrictTransport.pages[_cardKind] = [
        cardRow('c4', 'Fresh', updatedAt: t5),
      ];
      await restrictEngine.fullResync(clearData: true);
      expect((await db.select(db.cards).get()).map((card) => card.id), ['c4']);

      await recreateCardsWithSelfFk(onDelete: 'CASCADE');
      final cascadeTransport = _ByKindTransport({
        _cardKind: [cardRow('c1', 'Root'), cardRow('c2', 'Child')],
      });
      final cascadeEngine = startEngine(cascadeTransport, [cardTable()]);
      await cascadeEngine.fullResync(clearData: true);
      await db.customStatement(
        "UPDATE cards SET parent_id = 'c1', title = 'Stuck' WHERE id = 'c2'",
      );
      await markStuck(_cardKind, 'c2');

      cascadeTransport.pages[_cardKind] = [
        cardRow('c1', 'Root v2', updatedAt: t5),
        cardRow('c2', 'Child v2', updatedAt: t5),
      ];
      await cascadeEngine.fullResync(clearData: true);
      final titles = {
        for (final card in await db.select(db.cards).get()) card.id: card.title,
      };
      expect(titles, {'c1': 'Root v2', 'c2': 'Stuck'});
    });

    test(
      'defers child pull when parent pull fails and resumes cleanly',
      () async {
        await recreateScopedWithFk();
        final byKind = _ByKindTransport({
          _kind: [serverRow('u1', 'Alice')],
          _scopedKind: [scopedRow('u1', 'w1', 'Wallet')],
        })..failingKinds.add(_kind);
        final syncEngine = startEngine(byKind, [
          table,
          scopedTable(),
        ], config: const SyncConfig(skipInvalidPulledRows: true));

        await expectLater(
          syncEngine.fullResync(clearData: true),
          throwsA(isA<SyncException>()),
        );
        expect(byKind.pulledKinds, [_kind]);
        expect(await db.getCursor(_scopedKind), isNull);

        byKind.failingKinds.clear();
        byKind.pulledKinds.clear();
        await syncEngine.sync(pushKinds: const {});
        expect(byKind.pulledKinds, [_kind, _scopedKind]);
        expect((await db.select(db.scopedItems).get()).map((row) => row.id), [
          'w1',
        ]);
      },
    );
  });

  test(
    'SynchronizableTableFilters isAlive and isDeleted match tombstones',
    () async {
      final now = DateTime.utc(2026, 5, 1, 12);
      await db.batch((batch) {
        batch.insertAll(db.testItems, [
          TestItemsCompanion.insert(id: 'alive', name: 'Alive', updatedAt: now),
          TestItemsCompanion.insert(
            id: 'server-del',
            name: 'Server Deleted',
            updatedAt: now,
            deletedAt: Value(now),
          ),
          TestItemsCompanion.insert(
            id: 'local-del',
            name: 'Local Deleted',
            updatedAt: now,
            deletedAtLocal: Value(now),
          ),
        ]);
      });

      final alive = await (db.select(
        db.testItems,
      )..where((row) => row.isAlive)).get();
      final deleted = await (db.select(
        db.testItems,
      )..where((row) => row.isDeleted)).get();

      expect(alive.map((row) => row.id), ['alive']);
      expect(
        deleted.map((row) => row.id),
        unorderedEquals(['server-del', 'local-del']),
      );
    },
  );
}

final class _ByKindTransport extends MockTransport {
  _ByKindTransport(this.pages);

  final Map<String, List<Map<String, Object?>>> pages;
  final Set<String> failingKinds = {};
  final List<String> pulledKinds = [];

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pullCallCount++;
    lastAfterId = afterId;
    pulledKinds.add(kind);
    if (failingKinds.contains(kind)) {
      throw const TransportException('Simulated 503', statusCode: 503);
    }
    return PullPage(items: pages[kind] ?? const []);
  }
}
