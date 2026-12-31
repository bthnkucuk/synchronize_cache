import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/remote_changes.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// The sync of one signed-in session, and everything around it: the
/// session's scope for sync, built when the user signs in and closed —
/// in order — when they sign out or another user signs in.
///
/// - [service]: the engine over the user's database, with the REST
///   transport against the backend and the live feed that wakes it — one
///   connection;
/// - [conflicts]: the todos that wait for the user's decision;
/// - [itemStates]: where each item on screen stands, for its chip;
/// - [log]: what the sync did, in words — the sync log's lines;
/// - [runs]: every run of the sync with every record it touched — the sync
///   log tab and its sheet per run, told from the engine's events and from
///   its traffic ([SyncWire]);
/// - [network]: the device's airplane mode, shared by every session.
///
/// The screens read these through the session; the app bar's status reads
/// [events], [link] and [watchQueued].
final class SessionSync {
  /// [client] is what the requests go through, underneath [network], which
  /// switches them off; the transport puts the user's token on each, and a
  /// new one after a `401` ([credentials]). [settings] keeps the
  /// sync panel's switches; with [liveUpdates] false the live feed stays off
  /// (tests), and [connectLiveFeed] opens its socket (a fake, in tests).
  /// [device] is this device (`Device.id`): every request of the sync says
  /// it (`X-Device-Id`), and the sync log tells runs from its side. With
  /// [followLifecycle] the sync catches up when the app comes back on
  /// screen, and its automatic sync waits while it is hidden; with
  /// [connectivity], it catches up when the network comes back
  /// (`SyncService`). With [socketIoUpdates] the readings are woken over the
  /// backend's socket.io feed and pulled by an engine of their own — the
  /// readings the Tables page sends in batches (case L6).
  new({
    required this._db,
    required Uri backendUrl,
    required UserCredentials credentials,
    required this.userId,
    required this.network,
    http.Client? client,
    SyncSettings? settings,
    this.liveUpdates = true,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
    this.device,
    SyncLeadership? leadership,
    bool followLifecycle = false,
    Connectivity? connectivity,
    bool socketIoUpdates = false,
  }) : todoTable = todoSyncTable(_db),
       noteTable = noteSyncTable(_db),
       caseTables = caseSyncTables(_db) {
    log = SyncLog();
    remoteChanges = RemoteChanges(self: device ?? '');
    runs = SyncRunLog(
      device: device ?? '',
      store: SyncRunStore(_db),
      maxAttempts: const SyncConfig().maxOutboxTryCount,
    );
    // The sync's own client: what it sends and what comes back is told to
    // the run log, and every request says which device it comes from — the
    // readings' pulls too, which its engine of their own makes.
    _wire = SyncWire(
      backendUrl: backendUrl,
      kinds: {
        todoTable.kind,
        noteTable.kind,
        for (final table in caseTables) table.kind,
        FeatureKinds.readings,
      },
      inner: client,
      device: device,
      reads: SyncWireReads(_db, {
        'todos': rowReaderOf(_db, todoTable),
        'notes': rowReaderOf(_db, noteTable),
        ...caseRowReaders(_db),
        FeatureKinds.readings: rowReaderOf(_db, readingSyncTable(_db)),
      }),
      onFact: (fact) {
        runs.recordWire(fact);
        remoteChanges.record(fact);
        if (fact is PullFact) {
          service
            ..noteEchoes(fact.kind, fact.ownRows(device))
            ..noteReadAgain(fact.kind, fact.readAgainRows(device));
        }
      },
    );
    conflicts = ConflictHandler(log: log);
    service = SyncService(
      db: _db,
      backendUrl: backendUrl,
      token: credentials.authorization,
      refreshToken: credentials.renewedAuthorization,
      renewToken: credentials.renewAfterRejecting,
      todoTable: todoTable,
      noteTable: noteTable,
      conflicts: conflicts,
      log: log,
      client: _wire,
      network: network,
      settings: settings,
      userId: userId,
      device: device,
      liveUpdates: liveUpdates,
      connectLiveFeed: connectLiveFeed,
      extraTables: caseTables,
      extraConflictConfigs: caseConflictConfigs,
      leadership: leadership,
      followLifecycle: followLifecycle,
      connectivity: connectivity,
      socketIoTables: socketIoUpdates ? [readingSyncTable(_db)] : const [],
    );
    runs
      ..follow(service.events)
      ..followCalls(service.calls)
      ..followLines(log);
    itemStates = ItemSyncStateStore(
      db: _db,
      maxTryCount: service.maxOutboxTryCount,
      kinds: service.kinds,
      watchEntries: service.watchOutboxEntries,
      conflicts: conflicts,
      events: service.events,
    );
  }

  final AppDatabase _db;

  /// Whose data this syncs, and whose `/ws` frames wake it.
  final String userId;

  /// Whether the session follows the backend's `/ws` feed at all.
  final bool liveUpdates;

  /// This device; `null` in tests that do not care.
  final String? device;

  /// The device's airplane mode.
  final NetworkSwitch network;

  /// The engine's table of todos — `TodoRepository` writes through it.
  final SyncableTable<Todo> todoTable;

  /// The engine's table of notes — `NoteRepository` writes through it.
  final SyncableTable<Note> noteTable;

  /// The engine's tables of the conflict-strategy cases' kinds.
  final List<SyncableTable<dynamic>> caseTables;

  late final SyncLog log;

  /// Every run of the sync, with every record it touched.
  late final SyncRunLog runs;

  /// The newest change of another device a pull brought here: what the
  /// sync panel says in "Last change from device B · 0.6 s ago".
  late final RemoteChanges remoteChanges;

  late final SyncWire _wire;
  late final ConflictHandler conflicts;
  late final SyncService service;
  late final ItemSyncStateStore itemStates;

  bool _closed = false;

  /// The kinds the engine syncs.
  Set<String> get kinds => service.kinds;

  /// What the engine does: runs starting and ending, their errors.
  Stream<SyncEvent> get events => service.events;

  /// How the live feed's connection stands.
  ValueListenable<WakeLinkStatus> get link => service.live.link;

  /// The live feed, for the sync panel.
  LiveUpdates get live => service.live;

  /// The changes waiting in this user's outbox that this sync sends — of
  /// its engine's [kinds] — as they come and go. The readings wait in the
  /// same outbox for an engine of their own ("Send the readings"): counted
  /// here, two refused ones read "2 waiting" for good, which no Send now
  /// could send (QA round 4, N32).
  Stream<int> watchQueued() => _db.outbox.watchPendingCount(kinds: kinds);

  /// Starts following the outbox, what the settings ask for — automatic
  /// sync, live updates — and the chips.
  Future<void> start() async {
    await service.start();
    itemStates.start();
    // The runs kept from before come when they come: the log waits for
    // them, the sync does not.
    unawaited(runs.load());
  }

  /// Pushes what is queued and pulls what changed, now — the app bar's
  /// status, which says how it went itself.
  Future<SyncStats> syncNow() => service.sync(announce: false);

  /// Ends the sync of this session, in order: the open conflicts are
  /// deferred first — nobody decides for a user who is not there, and a run
  /// waiting for a dialog would never end — then the run under way
  /// finishes, and the engine, the chips and the log close. The outbox stays
  /// as it is: what was queued goes out at this user's next sync.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await conflicts.close();
    await service.close();
    await itemStates.close();
    await runs.close();
    await remoteChanges.close();
    await log.close();
    _wire.close();
  }
}
