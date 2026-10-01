import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/lab/cubit/search_lab_runner.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario_scratch.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/authorized_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/data/session_sync.dart';
import 'package:docs_example/features/sync/data/switchable_client.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// What opening a [Session] takes from the app: which backend, which device,
/// and how a database is opened.
final class SessionEnvironment {
  /// [auth] signs users in; without one, a client of [backendUrl] that goes
  /// through [network] — the Sync lab's "no connection" cuts sign-ins too.
  factory({
    required Uri backendUrl,
    required Device device,
    AuthClient? auth,
    NetworkSwitch? network,
    AppDatabase Function(String name)? openDatabase,
    http.Client? client,
    bool liveUpdates = true,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
    SyncLeadership Function(String name)? leadership,
    bool followLifecycle = false,
    Connectivity? connectivity,
    bool socketIoUpdates = false,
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
      connectLiveFeed: connectLiveFeed,
      leadership: leadership,
      followLifecycle: followLifecycle,
      connectivity: connectivity,
      socketIoUpdates: socketIoUpdates,
    );
  }

  new _({
    required this.backendUrl,
    required this.device,
    required this.network,
    required this.auth,
    required this.openDatabase,
    required this.client,
    required this.liveUpdates,
    required this.connectLiveFeed,
    required this.leadership,
    required this.followLifecycle,
    required this.connectivity,
    required this.socketIoUpdates,
  });

  final Uri backendUrl;
  final Device device;

  /// The Sync lab's airplane mode — the device's, so it stays as it is when
  /// another user signs in. The sync, the live feed, the sign-ins and the
  /// attachment downloads of every session go through it.
  final NetworkSwitch network;

  /// Signs the session's user in, and again after a `401`.
  final AuthClient auth;

  /// Opens the database called `device.databaseNameFor(user)`. Tests hand
  /// in an in-memory one; the name still says which it would have been.
  final AppDatabase Function(String name) openDatabase;

  /// What the session's requests go through; `null` for a fresh client.
  final http.Client? client;

  /// Whether a session follows the backend's `/ws` feed. Tests switch it
  /// off, or hand in [connectLiveFeed] to talk to a fake.
  final bool liveUpdates;

  /// Opens the feed's WebSocket; `null` for a real one.
  final WebSocketChannel Function(Uri url)? connectLiveFeed;

  /// Which tab of this device runs the sync of a user — named by device and
  /// user: on the web the tabs of one device share its databases, and one
  /// of them sends (`acquireSyncLeadership`). `null`: this tab, always.
  final SyncLeadership Function(String name)? leadership;

  /// Whether a session follows the app's lifecycle: hidden, its automatic
  /// sync waits; back on screen, it catches up (`AppLifecycleSyncHandler`).
  /// The app's sessions do; a test's, only when it says so.
  final bool followLifecycle;

  /// The device's network, whose return after a loss a session catches up
  /// after (`NetworkSyncHandler`): the plugin's `Connectivity`, over the
  /// demo's platform (`DemoConnectivity`). `null`: not followed — a test
  /// that does not say.
  final Connectivity? connectivity;

  /// Whether a session's readings are woken over the backend's socket.io
  /// feed (`/socket_io/`, case L6) — pulled by an engine of their own when
  /// it says so, with live updates on. The app's sessions are; a test's,
  /// only when it says so: the socket goes to the backend's host.
  final bool socketIoUpdates;
}

/// Everything that belongs to one signed-in user on this device: their
/// database, the token that syncs it, the repositories and the search index
/// on it, and the sync — the session's scope.
///
/// A switch of user closes one session and opens another; nothing is shared
/// between them except the backend and the device's network switch. That is
/// the whole design (the "Users" chapter of the sync engine's documentation
/// says why): the engine keeps one cursor per kind and an outbox without a
/// user column, so a database shared by two users would push one user's
/// queued changes with the other one's token. With a database per user, a
/// user's unsent changes wait in their database until they are back, and
/// switching back costs no pull. The library holds the design to it: a
/// database is claimed for the user it is first opened for
/// (`claimSyncOwner`, and the engine's `owner`), and [open] refuses it for
/// anybody else with a `DatabaseOwnerException`.
///
/// The screens are handed what they show from here — `todos`, `notes`,
/// `search`, `sync` — and are built again for the next session.
final class Session {
  new _({
    required this.environment,
    required this.userId,
    required this.databaseName,
    required this.credentials,
    required this.db,
    required this.todos,
    required this.notes,
    required this.cases,
    required this.search,
    required this.labData,
    required this.labRunner,
    required this.labActions,
    required this.sync,
    required this.downloads,
    required this.scratch,
    required this._client,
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
    final signedIn = await credentials.renew();
    log(
      LogTopic.session,
      signedIn
          ? '$userId signed in with the server'
          : '$userId opened without the server — it could not be reached',
      level: signedIn ? LogLevel.info : LogLevel.warning,
    );

    final databaseName = environment.device.databaseNameFor(userId);
    final db = environment.openDatabase(databaseName);
    // The database is this user's, or it does not open: the library keeps
    // the user a database was first synced for and refuses anybody else
    // (`DatabaseOwnerException`) — before a screen shows it or a sync sends
    // its queue with this user's token. One database per (device, user)
    // never meets that; a mistake in it would.
    try {
      await db.claimSyncOwner(userId);
    } on Object {
      await db.close();
      rethrow;
    }
    // What this session sends to the backend carries the user's token: the
    // sync's own requests from its transport, which renews the token after
    // a `401` inside the request; the attachments and the lab through this
    // client, which carries it to the backend and nowhere else.
    final client = AuthorizedClient(
      credentials,
      backendUrl: environment.backendUrl,
      inner: environment.client,
    );
    final sync = SessionSync(
      db: db,
      backendUrl: environment.backendUrl,
      credentials: credentials,
      userId: userId,
      network: environment.network,
      client: environment.client,
      settings: SyncSettings(db),
      liveUpdates: environment.liveUpdates,
      connectLiveFeed: environment.connectLiveFeed,
      device: environment.device.id,
      leadership: environment.leadership?.call(
        'docs_example.sync.${environment.device.id}.$userId',
      ),
      followLifecycle: environment.followLifecycle,
      connectivity: environment.connectivity,
      socketIoUpdates: environment.socketIoUpdates,
    );
    // An attachment is as private as its note, and its download is this
    // device's request: the user's token, and the device's network switch.
    final downloads = SwitchableClient(environment.network, inner: client);
    final search = AppSearch(db, client: downloads);
    final labData = SearchLabData(db);
    final session = Session._(
      environment: environment,
      userId: userId,
      databaseName: databaseName,
      credentials: credentials,
      db: db,
      todos: TodoRepository(
        db,
        sync.todoTable,
        userId: userId,
        deviceId: environment.device.id,
      ),
      notes: NoteRepository(
        db,
        sync.noteTable,
        userId: userId,
        deviceId: environment.device.id,
      ),
      cases: CaseRepository(
        db,
        userId: userId,
        deviceId: environment.device.id,
      ),
      search: search,
      labData: labData,
      labRunner: SearchLabRunner(data: labData, search: search),
      // The pretend other device: the user's token, and not the device's
      // network switch — the lab arms its experiments while offline too.
      labActions: LabActions(
        backendUrl: environment.backendUrl,
        user: userId,
        client: client,
      ),
      sync: sync,
      downloads: downloads,
      scratch: ScenarioScratch(environment.openDatabase),
      client: client,
    );
    try {
      // Awaited so the first frame shows the real state; neither waits for
      // the index to be complete or for a sync.
      await session.search.start(userId: userId);
      await sync.start();
    } on Object {
      await session.close();
      rethrow;
    }
    log(LogTopic.session, '$userId has $databaseName open');
    return session;
  }

  /// What the session was opened with: the backend, the device, how a
  /// database is opened — what the lab's scenarios run their made-up users
  /// against, beside this user.
  final SessionEnvironment environment;

  /// Who this session belongs to.
  final String userId;

  /// The database file of this user on this device.
  final String databaseName;

  /// The user's token, renewed when the server refuses it.
  final UserCredentials credentials;

  final AppDatabase db;

  /// The user's todos.
  final TodoRepository todos;

  /// The user's notes.
  final NoteRepository notes;

  /// The user's records of the conflict-strategy cases: tags, this device's
  /// preferences, a reading position, a tally.
  final CaseRepository cases;

  /// The user's search index: the todos, the notes with their attachments,
  /// and the Search lab's kinds.
  final AppSearch search;

  /// The Search lab's generated rows.
  final SearchLabData labData;

  /// The Search lab's generator: one run at a time, whichever page started
  /// it, and it goes on while another page is on screen.
  final SearchLabRunner labRunner;

  /// What the Sync lab does to the server, as another device of this user.
  final LabActions labActions;

  /// The sync, and what is around it: conflicts, the chips, the log.
  final SessionSync sync;

  /// What the attachment downloads go through: the user's token, and the
  /// device's network switch.
  final http.Client downloads;

  /// The scratch databases the lab's scenario lists run on — opened the
  /// first time a list's page asks, closed with the session.
  final ScenarioScratch scratch;

  final http.Client _client;

  /// How long [close] waits for the search index to let go.
  static const _searchStopLimit = Duration(milliseconds: 250);

  bool _closed = false;

  /// Ends the session and closes the database, after everything that uses
  /// it has stopped: the sync first — its open conflicts deferred, the run
  /// under way let finish — then the indexing pass under way. Queued
  /// changes stay queued: they are in this user's database, and go out the
  /// next time this user syncs.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // A generator run stops after the batch it is writing.
    await labRunner.close();
    // After the scenario or the reset that holds one now.
    await scratch.close();
    await sync.close();
    // The pass under way stops at its next batch, and its content callbacks
    // are not waited for. Bounded all the same — a sign-out or a switch of
    // user does not wait on the index: it is derived data, its queue is a
    // table, and a pass cut short is taken up again at this user's next
    // start; `dispose` lets a pass that is still running finish quietly.
    // (`stop` itself completes on a widget test's fake clock now; it used to
    // wait there for ever, on a stream cancel of the root zone.)
    await search.stop().timeout(_searchStopLimit, onTimeout: () {});
    search.dispose();
    _client.close();
    await db.close();
    log(LogTopic.session, '$userId closed $databaseName');
  }
}
