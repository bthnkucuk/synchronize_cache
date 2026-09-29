// A pull stores the tombstone of a row this device has, and counts it as a
// deletion; the tombstone of a row it never had is neither stored nor
// counted (QA F9 / proposal SE-4: a new device's first pull reported
// "1337 received (122 deletions)" and stored 122 deleted rows it never had).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late VersionedServer server;

  setUp(() {
    db = TestDatabase();
    server = VersionedServer();
  });

  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine() {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (e) => e.toJson(),
          toInsertable: (e) => e.toInsertable(),
          getId: (e) => e.id,
          getUpdatedAt: (e) => e.updatedAt,
        ),
      ],
      config: const SyncConfig(pageSize: 50),
    );
    addTearDown(e.dispose);
    return e;
  }

  /// What the pull's [CacheUpdateEvent]s of [run] add up to.
  Future<({int upserts, int deletes, int unknownDeletes, int pulled})> counted(
    SyncEngine<TestDatabase> e,
    Future<SyncStats> Function() run,
  ) async {
    var upserts = 0;
    var deletes = 0;
    var unknownDeletes = 0;
    final sub = e.events.listen((event) {
      if (event is CacheUpdateEvent) {
        upserts += event.upserts;
        deletes += event.deletes;
        unknownDeletes += event.unknownDeletes;
      }
    });
    final stats = await run();
    await pumpEventQueue();
    await sub.cancel();
    return (
      upserts: upserts,
      deletes: deletes,
      unknownDeletes: unknownDeletes,
      pulled: stats.pulled,
    );
  }

  String id(int i) => 'row-${i.toString().padLeft(3, '0')}';

  test('a new device\'s first pull: 100 rows on the server, 90 of them '
      'deleted — 10 stored, the 90 tombstones neither stored nor counted as '
      'deletions', () async {
    for (var i = 0; i < 100; i++) {
      server.writeAsAnotherDevice(id(i), {'name': 'row $i'});
    }
    for (var i = 0; i < 90; i++) {
      server.deleteAsAnotherDevice(id(i));
    }
    final e = engine();

    final counts = await counted(e, e.sync);

    expect(counts.pulled, 100, reason: 'received');
    expect(counts.upserts, 10);
    expect(counts.deletes, 0);
    expect(counts.unknownDeletes, 90);
    final stored = await db.select(db.testItems).get();
    expect(stored, hasLength(10));
    expect(stored.every((row) => row.deletedAt == null), isTrue);
  });

  test(
    'the tombstone of a row this device has is stored and counted',
    () async {
      for (var i = 0; i < 10; i++) {
        server.writeAsAnotherDevice(id(i), {'name': 'row $i'});
      }
      final e = engine();
      await e.sync();
      for (var i = 0; i < 4; i++) {
        server.deleteAsAnotherDevice(id(i));
      }
      // A row made and deleted elsewhere since: never here.
      server
        ..writeAsAnotherDevice('elsewhere', {'name': 'short-lived'})
        ..deleteAsAnotherDevice('elsewhere');

      final counts = await counted(e, e.sync);

      expect(counts.deletes, 4);
      expect(counts.unknownDeletes, 1);
      final rows = {
        for (final row in await db.select(db.testItems).get())
          row.id: row.deletedAt,
      };
      expect(rows.keys, hasLength(10));
      expect(rows.values.where((at) => at != null), hasLength(4));
    },
  );
}
