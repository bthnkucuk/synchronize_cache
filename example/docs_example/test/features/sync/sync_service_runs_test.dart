import 'dart:async';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// What the service knows about the runs under way — the ones it started
/// (a button, a live update, the automatic sync) and the ones the engine
/// starts by itself ("send right after every change") — followed by their
/// `runId` and `trigger` on the engine's events.
///
/// App review 2026-09-28 #1: a run of the engine's own that overlapped one
/// somebody asked for left the service "Syncing" for ever — the pill, the
/// panel's buttons, the log's "Sync now", every live pull after it — the
/// "send right after every change" switch was never applied nor saved, and
/// a sign-out waited 30 s.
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
    // Reads that take a moment, as in a browser: the order in which the
    // review met the bug there.
    db = createSlowTestDatabase();
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      settings: true,
    );
    sync = harness.sync;
    todos = TodoRepository(db, sync.todoTable, userId: 'alice');
    await sync.start();
  });

  tearDown(() async {
    backend.hold = null;
    await harness.close().timeout(const Duration(seconds: 5));
    await db.close();
  });

  Iterable<String> pathsOf(String method) => [
    for (final request in backend.requests)
      if (request.method == method) request.url.path,
  ];

  /// Holds every request until the returned function is called.
  void Function() holdTheServer() {
    final release = Completer<void>();
    backend.hold = release.future;
    return () {
      backend.hold = null;
      release.complete();
    };
  }

  // The review's probe: a slow server, a todo ticked with "send right after
  // every change" on — a push of the engine's own, under way — and a Sync
  // (Lab 07, "Edit twice, then send") while it runs.
  test('a run of the engine\'s own that a Sync overlaps: all of it ends, '
      'the Sync pulls what a push-only run would not, the switch is saved at '
      'once, and the service closes at once', () async {
    final created = await todos.create(title: 'Tick me off');
    await sync.sync();
    await sync.setPushOnChange(enabled: true);
    sync.clearMessage();
    backend.requests.clear();

    final release = holdTheServer();
    await todos.toggleCompleted((await todos.getById(created.id))!);
    // The engine's push, after its debounce: under way, held by the server.
    await until(() => sync.value.isSyncing);
    final pressed = sync.sync();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    release();
    await pressed;

    await until(() => !sync.value.isSyncing);
    expect(sync.value.activity, SyncActivity.idle);
    expect(sync.value.running, isEmpty);
    expect(sync.value.pending, 0);
    // The Sync asked for a pull the push under way did not do: it waited
    // for it and then pulled (the core's phase-aware join).
    expect(pathsOf('GET'), contains('/todos'));
    expect(pathsOf('PUT'), ['/todos/${created.id}']);

    // Switched off with nothing running: at once, applied and saved.
    await sync
        .setPushOnChange(enabled: false)
        .timeout(const Duration(seconds: 1));
    expect(sync.value.pushOnChange, isFalse);
    expect(await SyncSettings(db).pushOnChange(), isFalse);
    expect(harness.lines, contains('Changes now wait for a sync'));
    backend.requests.clear();
    await todos.update((await todos.getById(created.id))!, title: 'Waits');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(pathsOf('PUT'), isEmpty, reason: 'the switch is off');

    final watch = Stopwatch()..start();
    await harness.close().timeout(const Duration(seconds: 2));
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  // The same, the way the review met it in the browser: the Lab's slow
  // server, a todo ticked, then Lab 07 — "Edit twice, then send".
  test('Lab 07 ("Edit twice, then send") while the push after a tick is '
      'under way: both go out, and nothing stays "syncing"', () async {
    final lab = LabCubit(
      actions: LabActions(
        backendUrl: backendUrl,
        user: 'alice',
        client: _Authorized(backend.client, await signIn(backend, 'alice')),
      ),
      sync: sync,
      network: sync.network,
      todos: todos,
      notes: NoteRepository(db, sync.noteTable, userId: 'alice'),
    );
    addTearDown(lab.close);
    final created = await todos.create(title: 'First');
    await sync.sync();
    await sync.setPushOnChange(enabled: true);
    backend.requests.clear();

    final release = holdTheServer();
    await todos.toggleCompleted((await todos.getById(created.id))!);
    await until(() => sync.value.isSyncing);
    final edited = lab.twoQuickEdits();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    release();
    await edited;

    await until(() => !sync.value.isSyncing);
    await until(() => sync.value.pending == 0);
    expect(sync.value.activity, SyncActivity.idle);
    expect(sync.value.running, isEmpty);
    final server = backend.records['todos/${created.id}']!;
    expect(server['completed'], isTrue);
    expect(server['title'], 'First (2)');
  });

  test('the switch is saved at once while a run is going, and applied once '
      'it is over', () async {
    final release = holdTheServer();
    final running = sync.getChanges();
    await until(() => sync.value.isSyncing);

    await sync
        .setPushOnChange(enabled: true)
        .timeout(const Duration(milliseconds: 500));
    expect(sync.value.pushOnChange, isTrue);
    expect(await SyncSettings(db).pushOnChange(), isTrue);
    expect(
      harness.lines,
      contains(startsWith('Every change is now sent about')),
    );

    release();
    await running;
    await until(() => !sync.value.isSyncing);
    backend.requests.clear();
    await todos.create(title: 'Sent by itself');
    await until(() => pathsOf('PUT').isNotEmpty);
    await until(() => !sync.value.isSyncing && sync.value.pending == 0);
    expect(sync.value.activity, SyncActivity.idle);
  });

  test('the engine\'s pushes of two kinds and a button between them: every '
      'run ends, and so does the state', () async {
    final notes = NoteRepository(db, sync.noteTable, userId: 'alice');
    await sync.setPushOnChange(enabled: true);
    final release = holdTheServer();

    await todos.create(title: 'A todo');
    await notes.create(title: 'A note');
    await until(() => sync.value.isSyncing);
    final pressed = sync.sendNow();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    release();
    await pressed;

    await until(() => !sync.value.isSyncing);
    await until(() => sync.value.pending == 0);
    expect(sync.value.activity, SyncActivity.idle);
    expect(backend.records, hasLength(2));
  });

  test('the automatic sync is a run like any other: named, followed to its '
      'end, and it never hides a button\'s', () async {
    final runs = <SyncRunStarted>[];
    final ended = <SyncCompleted>[];
    final events = sync.events.listen((event) {
      if (event is SyncRunStarted) runs.add(event);
      if (event is SyncCompleted) ended.add(event);
    });
    addTearDown(events.cancel);
    await todos.create(title: 'Goes by itself');

    await sync.setAutoSync(
      const AutoSyncSettings(
        enabled: true,
        interval: Duration(milliseconds: 300),
      ),
    );
    await until(() => backend.records.isNotEmpty);
    await sync.setAutoSync(AutoSyncSettings.off);
    await until(() => !sync.value.isSyncing);

    expect(runs.map((run) => run.trigger), contains(SyncTrigger.auto));
    expect(
      ended.map((run) => run.runId).toSet(),
      containsAll(runs.map((run) => run.runId)),
    );
    expect(sync.value.activity, SyncActivity.idle);
    // Automatic: it leaves the message alone.
    expect(sync.value.message, isNull);
  });

  test('an automatic sync that cannot get through fails, and says so — it '
      'does not stay "syncing"', () async {
    await todos.create(title: 'Offline');
    backend.reachable = false;

    await sync.setAutoSync(
      const AutoSyncSettings(
        enabled: true,
        interval: Duration(milliseconds: 300),
      ),
    );
    await until(() => sync.value.activity == SyncActivity.failed);
    await sync.setAutoSync(AutoSyncSettings.off);
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(sync.value.activity, SyncActivity.failed);
    expect(sync.value.running, isEmpty);
    // The failure of a run nobody asked for is the log's and the pill's,
    // not a message.
    expect(sync.value.message, isNull);
  });
}

/// The lab's client: the user's token on every request, as the session's
/// is.
final class _Authorized extends http.BaseClient {
  new(this._inner, this._authorization);

  final http.Client _inner;
  final String _authorization;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = _authorization;
    return _inner.send(request);
  }
}
