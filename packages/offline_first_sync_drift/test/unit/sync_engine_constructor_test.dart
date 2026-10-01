// What the SyncEngine constructor promises, whatever form it is written in.
//
// A database without `SyncDatabaseMixin` is not among them since 0.3.0: it
// does not compile (`SyncEngine<DB extends SyncDatabaseMixin>`), where it used
// to be an `ArgumentError` when the engine was made — the test of that error
// went with it.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  SyncableTable<TestItem> table(String kind) => SyncableTable<TestItem>(
    kind: kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (e) => e.toJson(),
    toInsertable: (e) => e.toInsertable(),
    getId: (e) => e.id,
    getUpdatedAt: (e) => e.updatedAt,
  );

  test('an empty kind is refused', () {
    expect(
      () => SyncEngine<TestDatabase>(
        db: db,
        transport: MockTransport(),
        tables: [table('  ')],
      ),
      throwsArgumentError,
    );
  });

  test('two tables with the same kind are refused', () {
    expect(
      () => SyncEngine<TestDatabase>(
        db: db,
        transport: MockTransport(),
        tables: [table('items'), table(' items ')],
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains('Duplicate table kind'),
        ),
      ),
    );
  });

  test('an engine without tables syncs to nothing — every time', () async {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: MockTransport(),
      tables: const [],
    );
    addTearDown(engine.dispose);

    await engine.sync(); // the initial full resync
    // The ordinary path merges the per-kind results; with none it used to
    // fail with "Bad state: No element".
    final run = await engine.syncRun();

    expect(run.stats.pushed, 0);
    expect(run.stuckOpsCount, 0);
  });

  test('config defaults to SyncConfig(), and the services are there', () async {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: MockTransport(),
      tables: [table('test_item')],
    );
    addTearDown(engine.dispose);

    expect(engine.outbox, isA<OutboxService>());
    expect(engine.cursors, isA<CursorService>());
    expect(identical(engine.outbox, engine.outbox), isTrue);
    final stats = await engine.sync();
    expect(stats.errors, 0);
  });
}
