import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// The `/ws` feed, all the way to the sync: a frame from the backend ends in
/// a pull, through the same `SyncService` the sync panel drives — over one
/// connection.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late List<FakeFeedChannel> sockets;
  late List<Uri> addresses;
  late TestSync harness;

  FakeFeedChannel feed() => sockets.single;

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    sockets = [];
    addresses = [];
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      connectLiveFeed: (url) {
        addresses.add(url);
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    await harness.sync.start();
    feed().emit(jsonEncode({'type': 'hello', 'clients': 2}));
    // Connecting catches up: one pull of everything.
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    backend.requests.clear();
  });

  tearDown(() async {
    await harness.close();
    await db.close();
  });

  test('one connection, and it counts the other apps', () {
    expect(sockets, hasLength(1));
    expect(harness.sync.live.value.clients, 2);
  });

  // App review 2026-09-28 #4: the feed signed nobody in, and carried every
  // user's changes to every app.
  test("the feed is signed in with the user's token: a browser's WebSocket "
      'carries it in the address', () {
    final address = addresses.single;
    expect(address.path, '/ws');
    expect(address.scheme, 'ws');
    expect(address.queryParameters['token'], 'token-1');
  });

  test('a write on another of her devices, announced on /ws, ends in a pull '
      'of that kind', () async {
    feed().emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': 'todo-1',
        'at': '2026-09-27T12:00:00.000Z',
      }),
    );

    await until(
      () => backend.requests.isNotEmpty && !harness.sync.value.isSyncing,
    );

    expect(backend.requests.map((r) => r.url.path).toSet(), {'/todos'});
    expect(harness.sync.value.lastSync?.what, 'Live update');
    // Not somebody's button: nothing to tell.
    expect(harness.sync.value.message, isNull);
  });

  test('a write announced while a sync is running is pulled after it, not '
      'dropped', () async {
    final release = Completer<void>();
    backend.hold = release.future;
    final running = harness.sync.getChanges();
    await until(() => harness.sync.value.isSyncing);

    feed().emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': 'todo-2',
      }),
    );
    // Longer than the feed collects frames for: the pull is waiting.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    backend.hold = null;
    release.complete();
    await running;

    await until(
      () => backend.requests.where((r) => r.url.path == '/todos').length == 2,
    );
    await until(() => !harness.sync.value.isSyncing);
    expect(harness.sync.value.lastSync?.what, 'Live update');
  });

  test("another user's write pulls nothing", () async {
    feed().emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'bob',
        'id': 'todo-9',
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(backend.requests, isEmpty);
  });

  test('a kind this app does not sync pulls nothing', () async {
    feed().emit(
      jsonEncode({'type': 'changed', 'kind': 'docs', 'userId': 'alice'}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(backend.requests, isEmpty);
  });

  test('switched off, the socket closes and stays closed — remembered '
      'nowhere without settings', () async {
    await harness.sync.setLiveUpdates(enabled: false);

    expect(feed().closed, isTrue);
    expect(harness.sync.live.enabled, isFalse);
  });

  // QA 2026-09-28 F11: a push of this device came back as a live update of
  // its own row. The backend's frame names the device that wrote it
  // (`X-Device-Id`, package round C).
  test("this device's push, announced back to it on /ws, pulls nothing; "
      "another device's write to it pulls", () async {
    await harness.close();
    sockets.clear();
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      device: 'A',
      connectLiveFeed: (url) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    await harness.sync.start();
    feed().emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    final todos = TodoRepository(db, harness.sync.todoTable, userId: 'alice');
    final todo = await todos.create(title: 'Mine');
    await harness.sync.sendNow();
    backend.requests.clear();

    feed().emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': todo.id,
        'at': backend.records['todos/${todo.id}']!['updated_at'],
        'device': 'A',
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(
      backend.requests.where((request) => request.method == 'GET'),
      isEmpty,
    );
    expect(harness.sync.value.lastSync?.what, 'Send now');

    // Device B changes it: its frame wakes the todos.
    final stored = backend.write('todos', {
      ...backend.records['todos/${todo.id}']!,
      'title': 'Changed on B',
    }, userId: 'alice');
    feed().emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': todo.id,
        'at': stored['updated_at'],
        'device': 'B',
      }),
    );
    await until(() => harness.sync.value.lastSync?.what == 'Live update');
    expect(
      backend.requests.where(
        (request) => request.method == 'GET' && request.url.path == '/todos',
      ),
      isNotEmpty,
    );
    expect((await todos.getById(todo.id))!.title, 'Changed on B');
  });
}
