import 'dart:convert';
import 'dart:io';

import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// A todo's conflict waits for the user — for as long as they take, in
/// another section of the site, under a sheet. App review 2026-09-28 #9: it
/// used to hold everything else while it waited — the live updates of the
/// notes, the sync panel's buttons, the log's "Sync now"; the pill said
/// "Syncing" — and after a refresh it was forgotten until the next push ran
/// into it again.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('while a decision is pending', () {
    late FakeBackend backend;
    late AppDatabase db;
    late List<FakeFeedChannel> sockets;
    late TestSync harness;
    late SyncService sync;
    late TodoRepository todos;
    late NoteRepository notes;

    setUp(() async {
      backend = FakeBackend();
      db = createSlowTestDatabase();
      sockets = [];
      harness = TestSync(
        db,
        backend,
        authorization: await signIn(backend, 'alice'),
        connectLiveFeed: (_) {
          final socket = FakeFeedChannel();
          sockets.add(socket);
          return socket;
        },
      );
      sync = harness.sync;
      todos = TodoRepository(db, sync.todoTable, userId: 'alice');
      notes = NoteRepository(db, sync.noteTable, userId: 'alice');
      await sync.start();
      sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 1}));
      await until(() => sync.value.lastSync?.what == 'Live updates connected');
    });

    tearDown(() async {
      await harness.close().timeout(const Duration(seconds: 5));
      await db.close();
    });

    /// A todo edited here after another device changed it, and a Sync that
    /// runs into the conflict: its run waits for the answer.
    Future<Future<SyncStats>> conflictWaiting() async {
      final created = await todos.create(title: 'Call Ann');
      await sync.sync();
      backend.write('todos', {
        ...backend.records['todos/${created.id}']!,
        'title': 'Call Ann back',
      }, userId: 'alice');
      await todos.update(
        (await todos.getById(created.id))!,
        title: 'Call Ann today',
      );
      final run = sync.sync();
      await until(() => harness.conflicts.value.current != null);
      return run;
    }

    test('the sync says it waits for a decision, not that it is syncing — '
        'and a button pressed meanwhile runs what it can', () async {
      final run = await conflictWaiting();

      await until(() => sync.value.activity == SyncActivity.waiting);
      expect(sync.value.isSyncing, isFalse);

      await notes.create(title: 'Goes out meanwhile');
      final pressed = sync.sendNow();
      await until(
        () => backend.records.values.any(
          (record) => record['title'] == 'Goes out meanwhile',
        ),
      );
      // The notes went; the todos joined the run that waits.
      await until(() => sync.value.activity == SyncActivity.waiting);

      harness.conflicts.resolveWithLocal();
      await run;
      await pressed;
      await until(() => sync.value.activity == SyncActivity.idle);
    });

    test('a note another device changed still arrives live — also after a '
        'wake of the todos, which waits with them', () async {
      final run = await conflictWaiting();
      sockets.single.emit(
        jsonEncode({'type': 'changed', 'kind': 'todos', 'userId': 'alice'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      backend.write('notes', {
        'id': 'n1',
        'title': 'Written on the laptop',
        'body': '',
        'pinned': false,
      }, userId: 'alice');

      sockets.single.emit(
        jsonEncode({'type': 'changed', 'kind': 'notes', 'userId': 'alice'}),
      );

      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (await notes.getById('n1') == null) {
        if (DateTime.now().isAfter(deadline)) fail('the note never arrived');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(harness.conflicts.value.current, isNotNull, reason: 'it waits');

      harness.conflicts.resolveWithServer();
      await run;
    });
  });

  // After a refresh — a new session over the same database — the todo is
  // still marked, and the question comes back.
  test('a decision left open is remembered on this device, and asked again '
      'when the user is back', () async {
    final backend = FakeBackend();
    final files = Directory.systemTemp.createTempSync('pending_decision');
    addTearDown(() => files.deleteSync(recursive: true));
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: const Device('A'),
      auth: AuthClient(backendUrl: backendUrl, client: backend.client),
      openDatabase: (name) =>
          AppDatabase(NativeDatabase(File('${files.path}/$name.sqlite'))),
      client: backend.client,
      liveUpdates: false,
    );

    final first = await Session.open(environment, userId: 'alice');
    final created = await first.todos.create(title: 'Call Ann');
    await first.sync.service.sync();
    backend.write('todos', {
      ...backend.records['todos/${created.id}']!,
      'title': 'Call Ann back',
    }, userId: 'alice');
    await first.todos.update(
      (await first.todos.getById(created.id))!,
      title: 'Call Ann today',
    );
    final run = first.sync.service.sendNow();
    await until(() => first.sync.conflicts.value.current != null);
    // Gone without an answer.
    await first.close();
    await run;

    final second = await Session.open(environment, userId: 'alice');
    addTearDown(second.close);
    final chips = second.sync.itemStates..track(('todos', created.id));
    // Marked at once, from the database — and asked again, against what
    // the server has now.
    await until(
      () =>
          chips.stateFor('todos', created.id).status == ItemSyncStatus.conflict,
    );
    await until(() => second.sync.conflicts.value.current != null);
    expect(
      second.sync.conflicts.value.current!.serverTodo.title,
      'Call Ann back',
    );

    second.sync.conflicts.resolveWithLocal();
    await until(
      () =>
          backend.records['todos/${created.id}']!['title'] == 'Call Ann today',
    );
    await until(
      () => chips.stateFor('todos', created.id).status == ItemSyncStatus.synced,
    );
  });
}
