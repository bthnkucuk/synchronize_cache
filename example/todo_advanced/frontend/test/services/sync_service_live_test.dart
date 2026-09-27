import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/services/conflict_handler.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';

import '../helpers/fake_backend.dart';
import '../helpers/fake_feed_channel.dart';

/// The `/ws` feed, all the way to the sync: a frame from the backend ends in
/// a pull, through the same `SyncService` the sync panel drives.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late FakeFeedChannel feed;
  late SyncService sync;

  setUp(() async {
    backend = FakeBackend();
    db = AppDatabase(NativeDatabase.memory());
    feed = FakeFeedChannel();
    final signIn = await backend.client.post(
      Uri.parse('http://backend.test/auth/login'),
      body: jsonEncode({'user': 'alice'}),
    );
    final token = (jsonDecode(signIn.body) as Map<String, Object?>)['token'];
    sync = SyncService(
      db: db,
      baseUrl: 'http://backend.test',
      conflictHandler: ConflictHandler(),
      todoSync: todoSyncTable(db),
      token: () async => 'Bearer $token',
      userId: 'alice',
      client: backend.client,
      connectLiveFeed: (_) => feed,
    );
    await sync.start();
    feed.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    // Connecting catches up: one pull of everything.
    await _until(() => sync.lastSync?.what == 'Live update');
    backend.requests.clear();
  });

  tearDown(() async {
    await sync.close();
    await db.close();
  });

  test('a write on another of her devices, announced on /ws, ends in a pull '
      'of that kind', () async {
    feed.emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': 'todo-1',
        'at': '2026-09-27T12:00:00.000Z',
      }),
    );

    await _until(() => backend.requests.isNotEmpty && !sync.isSyncing);

    expect(backend.requests.map((r) => r.url.path).toSet(), {'/todos'});
    expect(sync.lastSync?.what, 'Live update');
  });

  test('a write announced while a sync is running is pulled after it, not '
      'dropped', () async {
    final release = Completer<void>();
    backend.hold = release.future;
    final running = sync.getChanges();
    await _until(() => sync.isSyncing);

    feed.emit(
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

    await _until(
      () => backend.requests.where((r) => r.url.path == '/todos').length == 2,
    );
    await _until(() => !sync.isSyncing);
    expect(sync.lastSync?.what, 'Live update');
  });

  test('another user\'s write pulls nothing', () async {
    feed.emit(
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
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for a condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
