import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'fake_backend.dart';

/// The backend the harness talks to.
final backendUrl = Uri.parse('http://backend.test');

/// Signs [user] in with [backend] and returns the `Authorization` header its
/// requests carry.
Future<String> signIn(FakeBackend backend, String user) async {
  final response = await backend.client.post(
    backendUrl.replace(path: '/auth/login'),
    body: jsonEncode({'user': user}),
  );
  final token = (jsonDecode(response.body) as Map<String, Object?>)['token'];
  return 'Bearer $token';
}

/// A [SyncService] over a database as a session builds it — with a
/// [ConflictHandler] and a [SyncLog] of its own — against a [FakeBackend]:
/// no live feed unless [connectLiveFeed] is given, the settings only with
/// `settings: true`.
final class TestSync {
  new(
    this.db,
    FakeBackend backend, {
    required String authorization,
    String userId = 'alice',
    NetworkSwitch? network,
    bool settings = false,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
  }) {
    conflicts = ConflictHandler(log: log);
    sync = SyncService(
      db: db,
      backendUrl: backendUrl,
      token: () async => authorization,
      todoTable: todoSyncTable(db),
      noteTable: noteSyncTable(db),
      conflicts: conflicts,
      log: log,
      client: backend.client,
      network: network,
      settings: settings ? SyncSettings(db) : null,
      userId: userId,
      liveUpdates: connectLiveFeed != null,
      connectLiveFeed: connectLiveFeed,
      requestTimeout: const Duration(seconds: 2),
    );
  }

  final AppDatabase db;
  final log = SyncLog();
  late final ConflictHandler conflicts;
  late final SyncService sync;

  /// The lines of the sync log.
  Iterable<String> get lines => log.value.map((entry) => entry.message);

  /// Closes it all, the conflicts first — as a session does.
  Future<void> close() async {
    await conflicts.close();
    await sync.close();
    await log.close();
  }
}

/// Waits until [condition] holds, and fails when it does not within
/// [timeout].
Future<void> until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('timed out waiting for a condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
