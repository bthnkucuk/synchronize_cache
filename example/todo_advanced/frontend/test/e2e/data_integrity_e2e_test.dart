@Tags(['e2e'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/todo_repository.dart';
import 'package:todo_advanced_frontend/services/conflict_handler.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';

import '../helpers/backend_server.dart';
import '../helpers/test_database.dart';

/// What the server and a fresh device hold after a sync, against the real
/// backend, which refuses a write made on an old version:
///
/// - several edits of a todo queued before its first sync — each made on
///   the version before it, a version the server has never seen. The Sync
///   lab's K1-10 covers edits of a todo that was synced already; tombstones
///   reaching a device are K2-43.
/// - text that often breaks on the way: unicode, long, empty and null.
///
/// Carried over from the e2e suite of the simple todo example, which was
/// removed. Its backend accepted any version, so the first of these never
/// met a server that checks.
void main() {
  late BackendServer server;
  late String token;
  late AppDatabase db;
  late TodoRepository repo;
  late ConflictHandler conflicts;
  late SyncService sync;

  String backendPath() {
    final current = Directory.current.path;
    return current.endsWith('frontend')
        ? '$current/../backend'
        : '$current/example/todo_advanced/backend';
  }

  Future<String> bearer() async => 'Bearer $token';

  /// A device: a database of its own, and the app's sync service on it.
  void openDevice() {
    db = createTestDatabase();
    final todoSync = todoSyncTable(db);
    repo = TodoRepository(db, todoSync);
    conflicts = ConflictHandler();
    sync = SyncService(
      db: db,
      baseUrl: server.baseUrl.toString(),
      conflictHandler: conflicts,
      todoSync: todoSync,
      token: bearer,
      liveUpdates: false,
    );
  }

  Future<void> closeDevice() async {
    sync.dispose();
    await db.close();
  }

  /// The todo as the server holds it.
  Future<Map<String, dynamic>> onServer(String id) async {
    final response = await http.get(
      server.baseUrl.replace(path: '/todos/$id'),
      headers: {'Authorization': await bearer()},
    );
    expect(response.statusCode, 200, reason: response.body);
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  setUpAll(() async {
    server = BackendServer(backendPath: backendPath());
    await server.start();
    final auth = AuthClient(backendUrl: server.baseUrl);
    token = await auth.login('e2e-data');
    auth.close();
  });

  tearDownAll(() => server.stop());

  setUp(openDevice);
  tearDown(closeDevice);

  test('several edits of a new todo before its first sync: the server keeps '
      'the last, and nothing conflicts', () async {
    var todo = await repo.create(title: 'Version 1');
    todo = await repo.update(todo, title: 'Version 2');
    todo = await repo.update(todo, title: 'Version 3');
    todo = await repo.update(todo, title: 'Final version');

    // Nobody else writes to this todo. A conflict would wait for the user,
    // so a sync that stops at one runs into this limit instead of passing.
    await sync.sync().timeout(const Duration(seconds: 60));

    expect((await onServer(todo.id))['title'], 'Final version');
    expect(conflicts.hasConflicts, isFalse);
    expect(await sync.getPendingCount(), 0);
  });

  test('unicode and long text arrive intact on a fresh device', () async {
    final unicode = await repo.create(
      title: '日本語タイトル 🚀 émojis',
      description: 'Описание на русском 中文描述 العربية',
    );
    final long = await repo.create(title: 'A' * 200, description: 'B' * 2000);
    await sync.sync();

    for (final todo in [unicode, long]) {
      final stored = await onServer(todo.id);
      expect(stored['title'], todo.title);
      expect(stored['description'], todo.description);
    }

    await closeDevice();
    openDevice();
    await sync.sync();

    for (final todo in [unicode, long]) {
      final pulled = await repo.getById(todo.id);
      expect(pulled?.title, todo.title);
      expect(pulled?.description, todo.description);
    }
  });

  test('a null and an empty description stay what they were', () async {
    final none = await repo.create(title: 'No description');
    final empty = await repo.create(
      title: 'Empty description',
      description: '',
    );
    await sync.sync();

    expect((await onServer(none.id))['description'], isNull);
    expect((await onServer(empty.id))['description'], '');

    await closeDevice();
    openDevice();
    await sync.sync();

    expect((await repo.getById(none.id))?.description, isNull);
    expect((await repo.getById(empty.id))?.description, '');
  });
}
