// lastWriteWins after the device's clock is corrected (QA proposal SE-5):
// which stamp decides, and why the engine does not re-stamp or clamp it.
//
// The set-up is the docs app's case C5: this device's clock 2 h ahead, an
// edit queued, the clock back on time, another device edits, a sync.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late VersionedServer server;

  /// Real time, as the server keeps it.
  final t0 = DateTime.utc(2026, 5, 1, 10);

  setUp(() {
    db = TestDatabase();
    server = VersionedServer(start: t0);
  });

  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: _kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (e) => e.toJson(),
    toInsertable: (e) => e.toInsertable(),
    getId: (e) => e.id,
    getUpdatedAt: (e) => e.updatedAt,
  );

  /// An engine deciding `test_item` conflicts by lastWriteWins, reading
  /// "now" from [now]; the conflicts it detects are added to [detected].
  SyncEngine<TestDatabase> engine(
    DateTime Function() now,
    List<Conflict> detected,
  ) {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table()],
      config: SyncConfig(clock: now),
      tableConflictConfigs: const {
        _kind: TableConflictConfig(strategy: ConflictStrategy.lastWriteWins),
      },
    );
    final sub = e.events.listen((event) {
      if (event is ConflictDetectedEvent) detected.add(event.conflict);
    });
    addTearDown(() async {
      await sub.cancel();
      e.dispose();
    });
    return e;
  }

  /// An edit of `a` stamped by a writer whose clock reads [at].
  Future<void> editAt(DateTime at, String name) async {
    final current = (await (db.select(
      db.testItems,
    )..where((t) => t.id.equals('a'))).getSingle());
    await SyncWriter<TestDatabase>(db, clock: () => at)
        .forTable(table())
        .replaceAndEnqueue(
          TestItem(id: 'a', updatedAt: at, name: name),
          baseUpdatedAt: current.updatedAt,
          changedFields: {'name'},
        );
  }

  test('an edit stamped while the clock ran 2 h ahead wins against a later '
      'edit elsewhere, also after the clock is corrected: the stamp it was '
      'queued with decides (C5 at +2 h → edit → on time)', () async {
    var now = t0;
    final detected = <Conflict>[];
    server.writeAsAnotherDevice('a', {'name': 'v0'});
    final e = engine(() => now, detected);
    await e.sync();

    // 10:59 by the server, 12:59 by this device.
    final real = t0.add(const Duration(minutes: 59));
    await editAt(real.add(const Duration(hours: 2)), 'read here');
    // The clock is corrected; another device edits at 11:00.
    server
      ..now = t0.add(const Duration(minutes: 59, seconds: 59))
      ..writeAsAnotherDevice('a', {'name': 'turned elsewhere'});
    now = t0.add(const Duration(hours: 1, minutes: 2));

    final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

    expect(stats.conflicts, 1);
    final conflict = detected.single;
    // The stamp the edit was queued with — not clamped to the engine's
    // "now" (11:02), which would not change the verdict either: every
    // version a push meets was written before it.
    expect(conflict.localTimestamp, real.add(const Duration(hours: 2)));
    expect(conflict.serverTimestamp, t0.add(const Duration(hours: 1)));
    expect(server.rows['a']!['name'], 'read here', reason: 'forced');
  });

  test('an edit that waited while a later edit reached the server loses: '
      'stamping it again when it is sent would make every edit that waited '
      'offline win', () async {
    var now = t0;
    final detected = <Conflict>[];
    server.writeAsAnotherDevice('a', {'name': 'v0'});
    final e = engine(() => now, detected);
    await e.sync();

    await editAt(t0.add(const Duration(minutes: 59)), 'read here, offline');
    server
      ..now = t0.add(const Duration(minutes: 59, seconds: 59))
      ..writeAsAnotherDevice('a', {'name': 'turned elsewhere'});
    // Back online half an hour later.
    now = t0.add(const Duration(hours: 1, minutes: 30));

    final stats = await e.sync(pushKinds: {_kind}, pullKinds: const {});

    expect(stats.conflicts, 1);
    expect(detected.single.localTimestamp, t0.add(const Duration(minutes: 59)));
    expect(server.rows['a']!['name'], 'turned elsewhere');
    expect(
      (await db.select(db.testItems).getSingle()).name,
      'turned elsewhere',
    );
  });
}
