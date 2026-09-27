import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/services/conflict_handler.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';

import '../helpers/fake_backend.dart';

/// A row the server holds and this device cannot store: the pull skips it
/// and keeps the rest, and the app has to say so — which row, and why —
/// instead of reporting a sync with "0 errors".
void main() {
  // The live feed, off here, still follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late ConflictHandler conflicts;
  late SyncService sync;

  Map<String, Object?> todo(String id, String title) => {
    'id': id,
    'user_id': 'alice',
    'title': title,
    'description': null,
    'completed': false,
    'priority': 3,
    'due_date': null,
    'updated_at': '2026-09-27T12:00:00.000Z',
    'deleted_at': null,
  };

  setUp(() async {
    backend = FakeBackend();
    db = AppDatabase(NativeDatabase.memory());
    conflicts = ConflictHandler();
    final signIn = await backend.client.post(
      Uri.parse('http://backend.test/auth/login'),
      body: jsonEncode({'user': 'alice'}),
    );
    final token = (jsonDecode(signIn.body) as Map<String, Object?>)['token'];
    // One the local table takes, and one it refuses: 300 characters of
    // title, from a server that took them before it knew better.
    backend.records
      ..['todos/fine'] = todo('fine', 'Buy milk')
      ..['todos/too-long'] = todo('too-long', 'x' * 300);
    sync = SyncService(
      db: db,
      baseUrl: 'http://backend.test',
      conflictHandler: conflicts,
      todoSync: todoSyncTable(db),
      token: () async => 'Bearer $token',
      userId: 'alice',
      client: backend.client,
      liveUpdates: false,
    );
    await sync.start();
  });

  tearDown(() async {
    await sync.close();
    conflicts.dispose();
    await db.close();
  });

  test('a pulled row this device cannot store is in the sync log, named by '
      'its id, with the reason', () async {
    await sync.getChanges();

    final errors = [
      for (final entry in conflicts.log)
        if (entry.level == SyncLogLevel.error) entry.message,
    ];
    expect(
      errors,
      contains(
        allOf(
          startsWith('Pull error: '),
          contains('(id too-long)'),
          contains('Must at most be 255 characters long'),
        ),
      ),
    );
    // Everything around it arrived.
    expect(await (db.select(db.todos)).get(), hasLength(1));
  });

  test('Full resync says why it did not bring everything', () async {
    await sync.fullResync();

    final last = sync.lastSync!;
    expect(last.what, 'Full resync');
    expect(last.firstError, isNotNull);
    expect(
      conflicts.log.map((entry) => entry.message),
      contains(contains('(id too-long)')),
    );
  });
}
