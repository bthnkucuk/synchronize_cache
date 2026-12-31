import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/failures/sync_message.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// What the sync panel drives: the buttons, what they leave in the state,
/// and the switches this device remembers.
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
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  test('starts idle, with nothing queued and nothing to say', () {
    expect(sync.value.activity, SyncActivity.idle);
    expect(sync.value.isSyncing, isFalse);
    expect(sync.value.message, isNull);
    expect(sync.value.lastSync, isNull);
    expect(sync.events, isA<Stream<SyncEvent>>());
  });

  test('counts what waits in the outbox', () async {
    await todos.create(title: 'Queued');

    await until(() => sync.value.pending == 1);
  });

  test('"Sync" sends what is queued, says how it went, and the message is '
      'cleared once shown', () async {
    await todos.create(title: 'Buy milk');

    final stats = await sync.sync();

    expect(stats.pushed, 1);
    expect(backend.records.values.single['title'], 'Buy milk');
    final last = sync.value.lastSync!;
    expect(last.what, 'Sync');
    // The pull after the push brings the server's version of it back.
    expect(last.headline, 'Sync — 1 sent, 1 received, 0 conflicts, 0 errors');
    expect(
      sync.value.message,
      isA<SyncRanMessage>()
          .having((m) => m.localized, 'localized', 'Sync finished')
          .having((m) => m.detail, 'detail', last.counts),
    );
    expect(harness.lines, contains(last.headline));
    await until(() => sync.value.pending == 0);

    sync.clearMessage();
    expect(sync.value.message, isNull);
  });

  test('a run that cannot get through fails, says so, and keeps the change '
      'queued', () async {
    await todos.create(title: 'Buy milk');
    backend.reachable = false;

    await expectLater(sync.sync(), throwsA(isA<SyncException>()));

    expect(sync.value.activity, SyncActivity.failed);
    expect(
      sync.value.message,
      isA<SyncFailedMessage>()
          .having(
            (m) => m.localized,
            'localized',
            'Sync failed — your changes are still queued',
          )
          .having((m) => m.detail, 'detail', 'No connection to the server'),
    );
    expect(await db.outbox.take(), hasLength(1));
  });

  test('a push that cannot get through finishes, and says why nothing was '
      'sent', () async {
    await todos.create(title: 'Buy milk');
    backend.reachable = false;

    final stats = await sync.sendNow();

    expect(stats.pushed, 0);
    expect(stats.errors, 1);
    expect(
      sync.value.message,
      isA<SyncRanMessage>()
          .having((m) => m.localized, 'localized', 'Send now finished')
          .having((m) => m.importance, 'importance', MessageImportance.warning)
          .having(
            (m) => m.detail,
            'detail',
            contains('No connection to the server'),
          ),
    );
    expect(await db.outbox.take(), hasLength(1));
  });

  test('a run the caller reports itself leaves the message alone', () async {
    await sync.sync(announce: false);

    expect(sync.value.message, isNull);
    expect(sync.value.lastSync!.what, 'Sync');
  });

  test('"Get changes" pulls what another device of hers wrote', () async {
    backend.write('todos', {
      'id': 't1',
      'title': 'From her phone',
      'completed': false,
      'priority': 3,
    }, userId: 'alice');

    final stats = await sync.getChanges();

    expect(stats.pulled, 1);
    expect((await todos.getById('t1'))!.title, 'From her phone');
  });

  test('automatic sync: on, counted down, remembered on this '
      'device', () async {
    const every15 = AutoSyncSettings(
      enabled: true,
      interval: Duration(seconds: 15),
    );

    await sync.setAutoSync(every15);

    expect(sync.value.autoSync, every15);
    final startedAt = sync.value.autoSyncStartedAt!;
    expect(
      sync.timeUntilNextAutoSync(startedAt.add(const Duration(seconds: 5))),
      const Duration(seconds: 10),
    );
    expect(harness.lines.last, 'Automatic sync on, every 15 seconds');

    await sync.setAutoSync(AutoSyncSettings.off);
    expect(sync.timeUntilNextAutoSync(), isNull);
  });

  test('the switches are read back by the next session on this '
      'device', () async {
    await sync.setAutoSync(
      const AutoSyncSettings(enabled: true, interval: Duration(minutes: 5)),
    );
    await sync.setPushOnChange(enabled: true);
    await harness.close();

    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      settings: true,
    );
    sync = harness.sync;
    await sync.start();

    expect(sync.value.autoSync.interval, const Duration(minutes: 5));
    expect(sync.value.autoSync.enabled, isTrue);
    expect(sync.value.pushOnChange, isTrue);
  });

  test('"send right after every change" pushes a write without a '
      'sync', () async {
    await sync.setPushOnChange(enabled: true);

    await todos.create(title: 'Sent by itself');

    await until(() => backend.records.isNotEmpty);
    expect(backend.records.values.single['title'], 'Sent by itself');
  });

  // QA 2026-09-28 #1: ticking a todo off in the list — an edit, laid over
  // the row inside a transaction of the repository's own — stayed queued
  // with "attempts 0 of 5", while a new note went out at once.
  group('"send right after every change" pushes an edit without a sync', () {
    bool sent(String kind, String id) => backend.requests.any(
      (request) => request.method == 'PUT' && request.url.path == '/$kind/$id',
    );

    test('a todo ticked off', () async {
      final created = await todos.create(title: 'Tick me off');
      await sync.sync();
      await sync.setPushOnChange(enabled: true);
      backend.requests.clear();
      final shown = (await todos.getById(created.id))!;

      final watch = Stopwatch()..start();
      await todos.toggleCompleted(shown);

      await until(() => sent('todos', created.id));
      // The engine's debounce, then the request: well under a second.
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(backend.records['todos/${created.id}']!['completed'], isTrue);
      await until(() => sync.value.pending == 0);
      expect(harness.lines, isNot(contains(startsWith('Push error'))));
    });

    test('a note edited, and a note pinned', () async {
      final notes = NoteRepository(db, sync.noteTable, userId: 'alice');
      final created = await notes.create(title: 'Draft');
      await sync.sync();
      await sync.setPushOnChange(enabled: true);
      backend.requests.clear();

      final renamed = await notes.update(
        (await notes.getById(created.id))!,
        title: 'Final',
      );
      await until(() => sent('notes', created.id));
      expect(backend.records['notes/${created.id}']!['title'], 'Final');

      backend.requests.clear();
      await notes.togglePinned((await notes.getById(renamed.id))!);
      await until(() => sent('notes', created.id));
      expect(backend.records['notes/${created.id}']!['pinned'], isTrue);
      await until(() => sync.value.pending == 0);
    });

    // The package's writer, called inside a transaction of the caller's own,
    // used to start the debounced push in that transaction's zone, where it
    // read through the committed transaction and failed without a word;
    // offline_first_sync_drift now makes the timer in the engine's zone.
    // The repositories still write an edit with `EditWriter` — one
    // transaction for the read, the edit and the write is the better shape.
    test('the package bug underneath is fixed: a writer inside a transaction '
        "of the caller's own still sends the edit", () async {
      final created = await todos.create(title: 'Nested');
      await sync.sync();
      await sync.setPushOnChange(enabled: true);
      backend.requests.clear();
      final writer = SyncWriter<AppDatabase>(db).forTable(sync.todoTable);

      await db.transaction(() async {
        final current = (await todos.getById(created.id))!;
        await writer.replaceAndEnqueue(
          current.copyWith(completed: true, updatedAt: DateTime.now().toUtc()),
          baseUpdatedAt: current.updatedAt,
          changedFields: {'completed'},
        );
      });
      await until(() => sent('todos', created.id));
      expect(backend.records['todos/${created.id}']!['completed'], isTrue);
      await until(() => sync.value.pending == 0);
    });
  });

  // App review 2026-09-28 #10: what the sync did without a word.
  group('said, not silent', () {
    test('a full resync says it starts, and why', () async {
      // This device has never synced: its first sync is a full resync.
      await sync.getChanges();
      expect(
        harness.lines,
        contains(
          'Full resync: everything is read again — this device has not '
          'read everything for a while, or never has',
        ),
      );

      await sync.fullResync();
      expect(
        harness.lines,
        contains('Full resync: everything is read again, as asked'),
      );
    });

    test('with live updates off, a session starts with a pull: another '
        'device\'s change is there without a button', () async {
      await harness.close();
      backend.write('todos', {
        'id': 'from-the-laptop',
        'title': 'Written on the laptop',
        'completed': false,
        'priority': 3,
      }, userId: 'alice');
      await SyncSettings(db).setLiveUpdates(value: false);

      harness = TestSync(
        db,
        backend,
        authorization: await signIn(backend, 'alice'),
        settings: true,
      );
      sync = harness.sync;
      await sync.start();

      final todos = TodoRepository(db, sync.todoTable, userId: 'alice');
      await until(() => sync.value.lastSync?.what == 'Pull at start');
      expect(
        (await todos.getById('from-the-laptop'))?.title,
        'Written on the laptop',
      );
      expect(sync.value.message, isNull, reason: 'nobody asked for it');
    });

    test('with live updates on, the feed\'s catch-up is the pull: none of '
        'its own at the start', () async {
      await harness.close();
      harness = TestSync(
        db,
        backend,
        authorization: await signIn(backend, 'alice'),
        settings: true,
      );
      sync = harness.sync;
      backend.requests.clear();
      await sync.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(backend.requests.where((r) => r.method == 'GET'), isEmpty);
    });
  });
}
