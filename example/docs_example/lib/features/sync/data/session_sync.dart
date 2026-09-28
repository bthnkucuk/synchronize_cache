import 'dart:async';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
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
/// - [log]: what the sync did, in words — the sync log tab;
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
  }) : todoTable = todoSyncTable(_db),
       noteTable = noteSyncTable(_db) {
    log = SyncLog();
    conflicts = ConflictHandler(log: log);
    service = SyncService(
      db: _db,
      backendUrl: backendUrl,
      token: credentials.authorization,
      refreshToken: credentials.renewedAuthorization,
      todoTable: todoTable,
      noteTable: noteTable,
      conflicts: conflicts,
      log: log,
      client: client,
      network: network,
      settings: settings,
      userId: userId,
      liveUpdates: liveUpdates,
      connectLiveFeed: connectLiveFeed,
    );
    itemStates = ItemSyncStateStore(
      db: _db,
      maxTryCount: service.maxOutboxTryCount,
      kinds: SyncService.kinds,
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

  /// The device's airplane mode.
  final NetworkSwitch network;

  /// The engine's table of todos — `TodoRepository` writes through it.
  final SyncableTable<Todo> todoTable;

  /// The engine's table of notes — `NoteRepository` writes through it.
  final SyncableTable<Note> noteTable;

  late final SyncLog log;
  late final ConflictHandler conflicts;
  late final SyncService service;
  late final ItemSyncStateStore itemStates;

  bool _closed = false;

  /// The kinds the engine syncs.
  Set<String> get kinds => SyncService.kinds;

  /// What the engine does: runs starting and ending, their errors.
  Stream<SyncEvent> get events => service.events;

  /// How the live feed's connection stands.
  ValueListenable<WakeLinkStatus> get link => service.live.link;

  /// The live feed, for the sync panel.
  LiveUpdates get live => service.live;

  /// The changes waiting in this user's outbox, as they come and go.
  Stream<int> watchQueued() => _db.watchOutboxCount();

  /// Starts following the outbox, what the settings ask for — automatic
  /// sync, live updates — and the chips.
  Future<void> start() async {
    await service.start();
    itemStates.start();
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
    await log.close();
  }
}
