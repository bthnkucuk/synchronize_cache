/// An automatic sync whose interval is shorter than its run — SP8 of the
/// edge-cases round (2026-10-02, `.claude/reviews/2026-10-02/
/// edge_cases.md`): a server that takes longer to answer than the interval
/// between two ticks. The ticks that come while a run is under way must join
/// it, not pile runs up behind it, and the service must be idle again once
/// the server answers.
library;

import 'dart:async';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late TestSync harness;
  late SyncService sync;
  late TodoRepository todos;

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      settings: true,
    );
    sync = harness.sync;
    todos = TodoRepository(db, sync.todoTable, userId: 'alice');
    await sync.start();
    await until(() => !sync.value.isSyncing);
  });

  tearDown(() async {
    backend.hold = null;
    await harness.close().timeout(const Duration(seconds: 5));
    await db.close();
  });

  test('ticks every 100 ms while the server holds a run for 700 ms join it: '
      'one run per kind, every run ends, the change reaches the server once, '
      'and the service is idle afterwards', () async {
    final started = <SyncRunStarted>[];
    final ended = <int>{};
    final events = sync.events.listen((event) {
      if (event is SyncRunStarted) started.add(event);
      if (event case SyncCompleted(:final runId?)) ended.add(runId);
      if (event case SyncErrorEvent(:final runId?)) ended.add(runId);
    });
    addTearDown(events.cancel);
    // The database's first sync — a full resync — is done: the ticks below
    // run the incremental sync, a run per kind.
    await sync.sync(announce: false);
    started.clear();
    final todo = await todos.create(title: 'Waits for a slow server');

    final release = Completer<void>();
    backend.hold = release.future;
    await sync.setAutoSync(
      const AutoSyncSettings(
        enabled: true,
        interval: Duration(milliseconds: 100),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final whileHeld = [...started];
    await sync.setAutoSync(AutoSyncSettings.off);
    backend.hold = null;
    release.complete();
    await until(() => !sync.value.isSyncing);

    final perKind = <String, int>{};
    for (final run in whileHeld) {
      for (final kind in run.kinds) {
        perKind.update(kind, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final puts = [
      for (final request in backend.requests)
        if (request.method == 'PUT' && request.url.path.endsWith(todo.id))
          request,
    ];
    final evidence =
        'Runs started while the server held them: ${whileHeld.length} '
        '($perKind, triggers ${whileHeld.map((run) => run.trigger.name).toSet()}); '
        'runs started in all ${started.length}, ended ${ended.length}; the '
        'todo was PUT ${puts.length} time(s); activity '
        '${sync.value.activity.name}.';

    expect(perKind.values, everyElement(1), reason: evidence);
    expect(
      ended,
      containsAll(started.map((run) => run.runId)),
      reason: evidence,
    );
    expect(puts, hasLength(1), reason: evidence);
    expect(
      backend.records.keys,
      contains('todos/${todo.id}'),
      reason: evidence,
    );
    expect(sync.value.activity, SyncActivity.idle, reason: evidence);
    printOnFailure(evidence);
  });
}
