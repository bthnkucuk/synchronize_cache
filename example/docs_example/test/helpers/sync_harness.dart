import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'fake_backend.dart';

/// The backend the harness talks to.
final backendUrl = Uri.parse('http://backend.test');

/// [backendUrl], under a name `TestSync`'s parameter does not hide.
final _harnessBackendUrl = backendUrl;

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
///
/// With a [device] it is built the way `SessionSync` builds it for the
/// sync log: its requests go through a [SyncWire] that says the device and
/// tells a [SyncRunLog] ([runs]) what it sees, and the conflict-strategy
/// cases' kinds are synced beside the todos and the notes.
///
/// With [followLifecycle] it follows the app's lifecycle through the
/// binding, and with [connectivity] the network, as the app's sessions do.
///
/// With [socketIo] the readings are woken over socket.io, as the app's
/// sessions' are: the backend is then at [backendUrl] — a
/// `SocketIoTestServer`'s, where the socket goes; the requests still go to
/// [backend], whatever their host.
final class TestSync {
  new(
    this.db,
    FakeBackend backend, {
    required String authorization,
    String userId = 'alice',
    NetworkSwitch? network,
    bool settings = false,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
    this.device,
    DateTime Function()? clock,
    SyncLeadership? leadership,
    bool followLifecycle = false,
    Connectivity? connectivity,
    Uri? backendUrl,
    bool socketIo = false,
  }) {
    final url = backendUrl ?? _harnessBackendUrl;
    conflicts = ConflictHandler(log: log);
    final device = this.device;
    if (device != null) {
      runs = SyncRunLog(device: device, store: SyncRunStore(db), clock: clock);
      wire = SyncWire(
        backendUrl: url,
        kinds: {'todos', 'notes', ...CaseKinds.all, FeatureKinds.readings},
        inner: backend.client,
        device: device,
        reads: SyncWireReads(db, {
          'todos': rowReaderOf(db, todoSyncTable(db)),
          'notes': rowReaderOf(db, noteSyncTable(db)),
          ...caseRowReaders(db),
          FeatureKinds.readings: rowReaderOf(db, readingSyncTable(db)),
        }),
        onFact: (fact) {
          runs!.recordWire(fact);
          if (fact is PullFact) {
            sync
              ..noteEchoes(fact.kind, fact.ownRows(device))
              ..noteReadAgain(fact.kind, fact.readAgainRows(device));
          }
        },
      );
    }
    sync = SyncService(
      db: db,
      backendUrl: url,
      token: () async => authorization,
      todoTable: todoSyncTable(db),
      noteTable: noteSyncTable(db),
      conflicts: conflicts,
      log: log,
      client: wire ?? backend.client,
      network: network,
      settings: settings ? SyncSettings(db) : null,
      userId: userId,
      device: device,
      liveUpdates: connectLiveFeed != null,
      connectLiveFeed: connectLiveFeed,
      requestTimeout: const Duration(seconds: 2),
      extraTables: device == null ? const [] : caseSyncTables(db),
      extraConflictConfigs: device == null ? const {} : caseConflictConfigs,
      leadership: leadership,
      followLifecycle: followLifecycle,
      connectivity: connectivity,
      socketIoTables: socketIo ? [readingSyncTable(db)] : const [],
    );
    runs
      ?..follow(sync.events)
      ..followCalls(sync.calls)
      ..followLines(log);
  }

  final AppDatabase db;
  final log = SyncLog();
  late final ConflictHandler conflicts;
  late final SyncService sync;

  /// This device, when the harness is built for the sync log.
  final String? device;

  /// The run log, when there is a [device].
  SyncRunLog? runs;

  /// The sync's client, when there is a [device].
  SyncWire? wire;

  /// The lines of the sync log.
  Iterable<String> get lines => log.value.map((entry) => entry.message);

  /// Closes it all, the conflicts first — as a session does.
  Future<void> close() async {
    await conflicts.close();
    await sync.close();
    await runs?.close();
    await log.close();
    wire?.close();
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
