// `fullResyncRun()` is `fullResync()` with the run's result: what an app
// shows after a repair used to be pieced together from the events stream.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;
  late MockTransport transport;
  late SyncEngine<TestDatabase> engine;

  setUp(() {
    db = TestDatabase();
    transport = MockTransport();
    engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      ],
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  test('returns what the run did, and the first thing that went '
      'wrong', () async {
    await db.enqueue(
      UpsertOp.create(
        kind: _kind,
        id: 'queued',
        payloadJson: const {'id': 'queued'},
      ),
    );
    transport.pullResponses.addAll([
      {'id': 'a', 'name': 'a', 'updated_at': '2026-05-01T00:00:00Z'},
      // Not a row this app can read: skipped and reported.
      {'id': 'b', 'updated_at': '2026-05-01T00:00:01Z'},
    ]);

    final result = await engine.fullResyncRun();

    expect(result.kindsPushed, {_kind});
    expect(result.kindsPulled, {_kind});
    expect(result.stats.pushed, 1);
    expect(result.push.pushed, 1);
    expect(result.pull.pulled, 2);
    expect(result.stuckOpsCount, 0);
    expect(result.firstError?.category, SyncErrorCategory.parse);
    expect(result.hadErrors, isTrue);
  });

  test('fullResync still answers with the stats', () async {
    final stats = await engine.fullResync();

    expect(stats, isA<SyncStats>());
  });

  test('callers at the same time share one run', () async {
    final results = await Future.wait([
      engine.fullResyncRun(),
      engine.fullResyncRun(),
    ]);

    expect(identical(results[0], results[1]), isTrue);
    expect(transport.pullCallCount, 1);
  });

  test('throws after dispose', () async {
    engine.dispose();

    await expectLater(engine.fullResyncRun(), throwsStateError);
  });
}
