// A sync must complete on a fake clock. The run's own listener on the
// events stream used to be cancelled with an `await` in `finally`; that
// cancel completes in the root zone, which a fake-async test never gets to
// run, and so the sync never completed there — an app's widget tests had to
// step out into real time to let a sign-out finish.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

void main() {
  /// Runs [body] on a fake clock with an engine over a fresh database, and
  /// says whether the future it returns completed within [within].
  bool completesOnAFakeClock(
    Future<Object?> Function(SyncEngine<TestDatabase> engine, TestDatabase db)
    body, {
    Duration within = const Duration(seconds: 5),
  }) {
    var completed = false;
    fakeAsync((async) {
      final db = TestDatabase();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: MockTransport(),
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
      unawaited(
        body(engine, db).then(
          (_) => completed = true,
          onError: (Object _) => completed = true,
        ),
      );
      async.elapse(within);
      engine.dispose();
      unawaited(db.close());
      async.flushMicrotasks();
    });
    return completed;
  }

  Future<void> queue(TestDatabase db) => db.enqueue(
    UpsertOp.create(kind: _kind, id: 'a', payloadJson: const {'id': 'a'}),
  );

  test('a push of one kind completes', () {
    expect(
      completesOnAFakeClock((engine, db) async {
        await queue(db);
        return engine.sync(pullKinds: const {});
      }),
      isTrue,
    );
  });

  test('a first sync — a full resync — completes', () {
    expect(
      completesOnAFakeClock((engine, db) async {
        await queue(db);
        return engine.sync();
      }),
      isTrue,
    );
  });

  test('fullResyncRun completes', () {
    expect(
      completesOnAFakeClock((engine, _) => engine.fullResyncRun()),
      isTrue,
    );
  });
}
