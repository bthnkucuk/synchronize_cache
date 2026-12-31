import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:search_engine/search_engine.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';

/// Two devices of one user and the backend between them, the whole way:
/// the session's repositories write through the outbox, the engine —
/// `createRestSyncEngine`, its requests carrying the user's token — pushes
/// to the backend's REST contract and pulls from it, and a write that meets
/// another device's edit reaches the conflict queue and waits for the user.
///
/// The backend is `FakeBackend`: the example backend's contract in memory —
/// `_baseUpdatedAt`, `409` with the `current` record, the force headers.
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late Session phone;
  late Session laptop;

  Future<Session> open(String device) => Session.open(
    SessionEnvironment(
      backendUrl: backendUrl,
      device: Device(device),
      auth: AuthClient(backendUrl: backendUrl, client: backend.client),
      openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
      client: backend.client,
      liveUpdates: false,
    ),
    userId: 'alice',
  );

  setUp(() async {
    backend = FakeBackend();
    phone = await open('A');
    laptop = await open('B');
  });

  tearDown(() async {
    await phone.close();
    await laptop.close();
  });

  /// The chip of [todo] on [session]'s screen.
  Future<ItemSyncStatus> chip(
    Session session,
    String kind,
    String id, {
    required ItemSyncStatus becomes,
  }) async {
    final store = session.sync.itemStates;
    if (!store.trackedKeys.contains((kind, id))) store.track((kind, id));
    await until(() => store.stateFor(kind, id).status == becomes);
    return store.stateFor(kind, id).status;
  }

  test('create → push → pull: a todo written on the phone arrives on the '
      'laptop as the server has it', () async {
    final todo = await phone.todos.create(
      title: 'Water the plants',
      description: 'The ferns too',
      priority: 2,
    );
    await chip(
      phone,
      'todos',
      todo.id,
      becomes: ItemSyncStatus.onlyOnThisDevice,
    );

    final sent = await phone.sync.service.sendNow();

    expect(sent.pushed, 1);
    final stored = backend.records['todos/${todo.id}']!;
    expect(stored['title'], 'Water the plants');
    expect(stored['user_id'], 'alice');
    expect(backend.callersOf('/todos'), everyElement('alice'));
    // The phone keeps the server's version: the base of its next edit.
    final version = DateTime.parse(stored['updated_at']! as String);
    expect(
      (await phone.todos.getById(todo.id))!.updatedAt.isAtSameMomentAs(version),
      isTrue,
    );
    expect(await phone.db.outbox.take(), isEmpty);
    await chip(phone, 'todos', todo.id, becomes: ItemSyncStatus.synced);

    final received = await laptop.sync.service.getChanges();

    expect(received.pulled, 1);
    final arrived = (await laptop.todos.getById(todo.id))!;
    expect(arrived.title, 'Water the plants');
    expect(arrived.description, 'The ferns too');
    expect(arrived.priority, 2);
    expect(arrived.userId, 'alice');
    expect(arrived.updatedAt.isAtSameMomentAs(version), isTrue);
    // Nothing told the laptop's index: the pull's write reached it through
    // the triggers.
    await laptop.search.indexNow();
    final found = await laptop.search.search(const SearchQuery(text: 'ferns'));
    expect(found.hits.single.id, todo.id);
  });

  test('a delete travels too: the laptop is left with a tombstone and the '
      'todo is gone from its list', () async {
    final todo = await phone.todos.create(title: 'Doomed');
    await phone.sync.service.sync();
    await laptop.sync.service.sync();
    expect(await laptop.todos.getAll(), hasLength(1));

    await phone.todos.delete((await phone.todos.getById(todo.id))!);
    await phone.sync.service.sync();
    await laptop.sync.service.sync();

    expect(backend.records['todos/${todo.id}']!['deleted_at'], isNotNull);
    expect(await laptop.todos.getAll(), isEmpty);
  });

  test('an edit that meets another device\'s edit reaches the conflict '
      'queue, waits for the user, and the merge reaches both', () async {
    final created = await phone.todos.create(title: 'Call Ann');
    await phone.sync.service.sync();
    await laptop.sync.service.sync();

    // The laptop renames it, and gets there first.
    await laptop.todos.update(
      (await laptop.todos.getById(created.id))!,
      title: 'Call Ann about the lease',
    );
    await laptop.sync.service.sendNow();

    // The phone, still on the old version, adds a description.
    await phone.todos.update(
      (await phone.todos.getById(created.id))!,
      description: const Value('Before Friday'),
    );
    final run = phone.sync.service.sendNow();

    final conflicts = phone.sync.conflicts;
    await until(() => conflicts.value.current != null);
    final ConflictInfo info = conflicts.value.current!;
    expect(info.isDelete, isFalse);
    expect(info.localTodo.description, 'Before Friday');
    expect(info.serverTodo.title, 'Call Ann about the lease');
    expect(info.conflictingFields, containsAll(['title', 'description']));
    expect(conflicts.value.conflicted, {('todos', created.id)});
    expect(
      await chip(phone, 'todos', created.id, becomes: ItemSyncStatus.conflict),
      ItemSyncStatus.conflict,
    );
    // The run waits for her; nothing else does.
    await until(
      () => phone.sync.service.value.activity == SyncActivity.waiting,
    );
    expect(phone.sync.service.value.isSyncing, isFalse);

    conflicts.resolveWithMerged(
      info.serverTodo.copyWith(description: Value(info.localTodo.description)),
    );
    await run;

    expect(conflicts.value.hasConflicts, isFalse);
    expect(await phone.db.outbox.take(), isEmpty);
    final merged = backend.records['todos/${created.id}']!;
    expect(merged['title'], 'Call Ann about the lease');
    expect(merged['description'], 'Before Friday');
    expect(
      phone.sync.log.value.map((entry) => entry.message),
      containsAll([
        'Conflict detected for "Call Ann"',
        'Resolved with merge: "Call Ann about the lease"',
      ]),
    );

    await laptop.sync.service.getChanges();
    expect(
      (await laptop.todos.getById(created.id))!.description,
      'Before Friday',
    );
  });

  test('a conflict nobody answers is deferred when the session closes, and '
      'asks again at the next sync', () async {
    final created = await phone.todos.create(title: 'Call Ann');
    await phone.sync.service.sync();
    await laptop.sync.service.sync();
    await laptop.todos.update(
      (await laptop.todos.getById(created.id))!,
      title: 'Call Ann back',
    );
    await laptop.sync.service.sendNow();
    await phone.todos.update(
      (await phone.todos.getById(created.id))!,
      title: 'Call Ann today',
    );
    final run = phone.sync.service.sendNow();
    await until(() => phone.sync.conflicts.value.current != null);

    await phone.sync.conflicts.close();
    await run;

    // Still queued: nobody decided for her.
    expect(await phone.db.outbox.take(), hasLength(1));
    expect(backend.records['todos/${created.id}']!['title'], 'Call Ann back');
  });

  test('notes settle a conflict by themselves: the title from here, the '
      'body from there', () async {
    final created = await phone.notes.create(title: 'Groceries', body: 'Milk');
    await phone.sync.service.sync();
    await laptop.sync.service.sync();

    await laptop.notes.update(
      (await laptop.notes.getById(created.id))!,
      body: const Value('Milk, bread'),
    );
    await laptop.sync.service.sendNow();
    await phone.notes.update(
      (await phone.notes.getById(created.id))!,
      title: 'Shopping',
    );

    await phone.sync.service.sync();

    expect(phone.sync.conflicts.value.hasConflicts, isFalse);
    final stored = backend.records['notes/${created.id}']!;
    expect(stored['title'], 'Shopping');
    expect(stored['body'], 'Milk, bread');
    expect(
      phone.sync.log.value.map((entry) => entry.message),
      contains(
        'Note "Shopping" merged automatically — title from this device, '
        'body from the other device.',
      ),
    );
    final note = (await phone.notes.getById(created.id))!;
    expect((note.title, note.body), ('Shopping', 'Milk, bread'));
  });

  // App review 2026-09-28 #3: an edit that met a deletion made elsewhere.
  group('an edit here that another device deleted', () {
    Future<void> deleteOnTheLaptop(String kind, String id) async {
      final laptopSync = laptop.sync.service;
      if (kind == 'todos') {
        await laptop.todos.delete((await laptop.todos.getById(id))!);
      } else {
        await laptop.notes.delete((await laptop.notes.getById(id))!);
      }
      await laptopSync.sendNow();
      expect(backend.records['$kind/$id']!['deleted_at'], isNotNull);
    }

    test('a todo asks, and "bring it back" revives it on the server with '
        'this device\'s edit', () async {
      final created = await phone.todos.create(title: 'Call Ann');
      await phone.sync.service.sync();
      await laptop.sync.service.sync();
      await deleteOnTheLaptop('todos', created.id);
      await phone.todos.update(
        (await phone.todos.getById(created.id))!,
        title: 'Call Ann today',
      );

      final run = phone.sync.service.sendNow();
      final conflicts = phone.sync.conflicts;
      await until(() => conflicts.value.current != null);
      final info = conflicts.value.current!;
      expect(info.isServerDeleted, isTrue);
      expect(info.isDelete, isFalse);
      expect(info.localTodo.title, 'Call Ann today');

      conflicts.resolveWithLocal();
      await run;

      final stored = backend.records['todos/${created.id}']!;
      expect(stored['deleted_at'], isNull);
      expect(stored['title'], 'Call Ann today');
      expect((await phone.todos.getById(created.id))!.deletedAt, isNull);
      expect(await phone.todos.getAll(), hasLength(1));
      await laptop.sync.service.getChanges();
      expect((await laptop.todos.getAll()).single.title, 'Call Ann today');
    });

    test('a todo let go stays deleted, here too', () async {
      final created = await phone.todos.create(title: 'Call Ann');
      await phone.sync.service.sync();
      await laptop.sync.service.sync();
      await deleteOnTheLaptop('todos', created.id);
      await phone.todos.update(
        (await phone.todos.getById(created.id))!,
        title: 'Call Ann today',
      );

      final run = phone.sync.service.sendNow();
      await until(() => phone.sync.conflicts.value.current != null);
      phone.sync.conflicts.resolveWithServer();
      await run;

      expect(backend.records['todos/${created.id}']!['deleted_at'], isNotNull);
      expect(await phone.todos.getAll(), isEmpty);
      expect(await phone.db.outbox.take(), isEmpty);
    });

    test('a note comes back by itself with the edit, and the log says it had '
        'been deleted there', () async {
      final created = await phone.notes.create(
        title: 'Groceries',
        body: 'Milk',
      );
      await phone.sync.service.sync();
      await laptop.sync.service.sync();
      await deleteOnTheLaptop('notes', created.id);
      await phone.notes.update(
        (await phone.notes.getById(created.id))!,
        title: 'Shopping',
      );

      await phone.sync.service.sync();

      expect(phone.sync.conflicts.value.hasConflicts, isFalse);
      final stored = backend.records['notes/${created.id}']!;
      expect(stored['deleted_at'], isNull);
      expect(stored['title'], 'Shopping');
      final note = (await phone.notes.getById(created.id))!;
      expect((note.title, note.deletedAt), ('Shopping', null));
      expect(await phone.notes.getAll(), hasLength(1));
      expect(
        phone.sync.log.value.map((entry) => entry.message),
        contains(
          'Note "Shopping" was deleted on another device while you edited it '
          'here — the edit wins and the note comes back. Delete it again if '
          'you still want it gone.',
        ),
      );
    });
  });

  test('a user\'s pull brings only their own records', () async {
    backend.write('todos', {
      'id': 'bobs',
      'title': 'Not hers',
      'completed': false,
      'priority': 3,
    }, userId: 'bob');

    final stats = await phone.sync.service.getChanges();

    expect(stats.pulled, 0);
    expect(await phone.todos.getById('bobs'), isNull);
  });

  test('events of the engine reach the app bar\'s status', () async {
    final seen = <SyncEvent>[];
    final subscription = phone.sync.events.listen(seen.add);
    addTearDown(subscription.cancel);

    await phone.sync.syncNow();
    await pumpEventQueue();

    expect(seen.whereType<SyncStarted>(), isNotEmpty);
    expect(seen.whereType<SyncCompleted>(), isNotEmpty);
    // The status says how it went itself: nothing is left in the state.
    expect(phone.sync.service.value.message, isNull);
  });
}
