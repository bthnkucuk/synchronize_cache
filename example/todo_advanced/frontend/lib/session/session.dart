import 'package:http/http.dart' as http;

import '../app/device.dart';
import '../auth/auth_client.dart';
import '../auth/authorized_client.dart';
import '../auth/user_credentials.dart';
import '../database/database.dart';
import '../repositories/note_repository.dart';
import '../repositories/settings_repository.dart';
import '../repositories/todo_repository.dart';
import '../search/app_search.dart';
import '../search/search_lab_data.dart';
import '../search/search_lab_runner.dart';
import '../services/conflict_handler.dart';
import '../services/lab_actions.dart';
import '../services/network_switch.dart';
import '../services/sync_service.dart';
import '../sync/note_sync.dart';
import '../sync/todo_sync.dart';

/// What opening a [Session] takes from the app: which backend, which device,
/// and how a database is opened.
final class SessionEnvironment {
  /// [auth] signs users in; without one it is a client of [backendUrl] that
  /// goes through [network] — the lab's "no connection" cuts sign-ins too.
  factory SessionEnvironment({
    required Uri backendUrl,
    required Device device,
    AuthClient? auth,
    NetworkSwitch? network,
    AppDatabase Function(String name)? openDatabase,
    http.Client? client,
    bool liveUpdates = true,
  }) {
    final airplane = network ?? NetworkSwitch();
    return SessionEnvironment._(
      backendUrl: backendUrl,
      device: device,
      network: airplane,
      auth:
          auth ??
          AuthClient(
            backendUrl: backendUrl,
            client: SwitchableClient(airplane, inner: client),
          ),
      openDatabase: openDatabase ?? ((name) => AppDatabase.open(name: name)),
      client: client,
      liveUpdates: liveUpdates,
    );
  }

  SessionEnvironment._({
    required this.backendUrl,
    required this.device,
    required this.network,
    required this.auth,
    required this.openDatabase,
    required this.client,
    required this.liveUpdates,
  });

  final Uri backendUrl;
  final Device device;

  /// The Sync lab's airplane mode — the device's, so it stays as it is when
  /// another user signs in. The sync, the live feed, the sign-ins and the
  /// attachment downloads of every session go through it; the lab's own
  /// actions, the pretend other device, do not.
  final NetworkSwitch network;

  /// Signs the session's user in, and again after a `401`.
  final AuthClient auth;

  /// Opens the database called `device.databaseNameFor(user)`. Tests hand
  /// in an in-memory one; the name still says which it would have been.
  final AppDatabase Function(String name) openDatabase;

  /// What every request of a session goes through — the sync, the
  /// attachment downloads, the lab's actions. `null` for a fresh client per
  /// part; the scenarios pass one that counts requests.
  final http.Client? client;

  /// Whether a session may follow the backend's `/ws` feed. The scenarios'
  /// sessions do not, so no wake-up can set a pull off in the middle of
  /// what they measure.
  final bool liveUpdates;
}

/// Everything that belongs to one signed-in user on this device: their
/// database, the repositories and both engines on it, and the token that
/// syncs it.
///
/// A switch of user closes one session and opens another; nothing is
/// shared between them except the backend. That is the whole design (the
/// "Users" chapter of `docs/sync-engine.md` says why): the sync engine keeps
/// one cursor per kind and an outbox without a user column, so a database
/// shared by two users would push one user's queued changes with the other
/// one's token. With a database per user, a user's unsent changes wait in
/// their database until they are back, and switching back costs no pull.
final class Session {
  Session._({
    required this.userId,
    required this.databaseName,
    required this.credentials,
    required this.db,
    required this.todos,
    required this.notes,
    required this.settings,
    required this.search,
    required this.conflicts,
    required this.sync,
    required this.labRunner,
    required this.labActions,
    required this.downloads,
  });

  /// Signs [userId] in and opens their data on this device.
  ///
  /// A sign-in that cannot reach the server does not stop the session: the
  /// data is local, and the first request that is refused with `401` signs
  /// in again — offline-first applies to signing in too.
  static Future<Session> open(
    SessionEnvironment environment, {
    required String userId,
  }) async {
    final credentials = UserCredentials(userId: userId, auth: environment.auth);
    await credentials.renew();

    final databaseName = environment.device.databaseNameFor(userId);
    final db = environment.openDatabase(databaseName);
    final todoSync = todoSyncTable(db);
    final noteSync = noteSyncTable(db);
    final settings = SettingsRepository(db);
    // An attachment is as private as its note: its download carries the
    // same token as the sync does. And it is this device's request, so the
    // lab's "no connection" cuts it like the sync.
    final downloads = SwitchableClient(
      environment.network,
      inner: AuthorizedClient(credentials, inner: environment.client),
    );
    final search = AppSearch(db, client: downloads);
    final conflicts = ConflictHandler();

    final session = Session._(
      userId: userId,
      databaseName: databaseName,
      credentials: credentials,
      db: db,
      todos: TodoRepository(db, todoSync, userId: userId),
      notes: NoteRepository(db, noteSync, userId: userId),
      settings: settings,
      search: search,
      conflicts: conflicts,
      sync: SyncService(
        db: db,
        baseUrl: environment.backendUrl.toString(),
        conflictHandler: conflicts,
        todoSync: todoSync,
        noteSync: noteSync,
        settings: settings,
        token: credentials.authorization,
        onUnauthorized: credentials.renew,
        userId: userId,
        client: environment.client,
        networkSwitch: environment.network,
        liveUpdates: environment.liveUpdates,
      ),
      // Above the screens, not inside one: a hundred thousand rows take
      // minutes, and leaving the Search tab must not stop them.
      labRunner: SearchLabRunner(data: SearchLabData(db), search: search),
      labActions: LabActions(
        backendUrl: environment.backendUrl.toString(),
        user: userId,
        client: AuthorizedClient(credentials, inner: environment.client),
      ),
      downloads: downloads,
    );

    try {
      // Awaited so the first frame shows the real state; `start` does not
      // wait for the index to be complete.
      await search.start(userId: userId);
      await session.sync.start();
      await session.labRunner.refresh();
    } on Object {
      await session.close();
      rethrow;
    }
    return session;
  }

  /// Who this session belongs to.
  final String userId;

  /// The database file of this user on this device.
  final String databaseName;

  /// The user's token, renewed when the server refuses it.
  final UserCredentials credentials;

  final AppDatabase db;
  final TodoRepository todos;
  final NoteRepository notes;

  /// This user's sync preferences on this device.
  final SettingsRepository settings;

  final AppSearch search;
  final ConflictHandler conflicts;
  final SyncService sync;
  final SearchLabRunner labRunner;
  final LabActions labActions;

  /// What the attachment downloads go through: the user's token, and the
  /// device's network switch.
  final http.Client downloads;

  bool _closed = false;

  /// Ends the session and closes the database, after everything that uses
  /// it has stopped.
  ///
  /// The order matters: open conflicts are deferred first — nobody decides
  /// for a user who is not there, and a sync waiting for a dialog would
  /// never end — then the generator, the sync and the indexer finish what
  /// they are doing, and only then does the database close. Queued changes
  /// stay queued: they are in this user's database, and go out the next
  /// time this user syncs.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    conflicts.close();
    await labRunner.close();
    await sync.close();
    await search.stop();
    search.dispose();
    labActions.dispose();
    downloads.close();
    labRunner.dispose();
    conflicts.dispose();
    await db.close();
  }
}
