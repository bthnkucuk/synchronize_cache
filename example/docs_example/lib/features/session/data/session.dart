import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/data/session_sync.dart';

/// What opening a [Session] takes from the app: which backend, which device,
/// and how a database is opened.
final class SessionEnvironment {
  SessionEnvironment({
    required this.backendUrl,
    required this.device,
    required this.auth,
    AppDatabase Function(String name)? openDatabase,
    this.client,
    this.liveUpdates = true,
    this.connectLiveFeed,
  }) : openDatabase = openDatabase ?? ((name) => AppDatabase.open(name: name));

  final Uri backendUrl;
  final Device device;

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
}

/// Everything that belongs to one signed-in user on this device: their
/// database, the token that syncs it, and the sync itself.
///
/// A switch of user closes one session and opens another; nothing is shared
/// between them except the backend. That is the whole design (the "Users"
/// chapter of the sync engine's documentation says why): the engine keeps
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
    required this.sync,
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
    final session = Session._(
      userId: userId,
      databaseName: databaseName,
      credentials: credentials,
      db: db,
      sync: SessionSync(
        db: db,
        backendUrl: environment.backendUrl,
        credentials: credentials,
        userId: userId,
        client: environment.client,
        liveUpdates: environment.liveUpdates,
        connectLiveFeed: environment.connectLiveFeed,
      ),
    );
    try {
      await session.sync.start();
    } on Object {
      await session.close();
      rethrow;
    }
    log(LogTopic.session, '$userId has $databaseName open');
    return session;
  }

  /// Who this session belongs to.
  final String userId;

  /// The database file of this user on this device.
  final String databaseName;

  /// The user's token, renewed when the server refuses it.
  final UserCredentials credentials;

  final AppDatabase db;
  final SessionSync sync;

  bool _closed = false;

  /// Ends the session and closes the database, after the sync that uses it
  /// has stopped. Queued changes stay queued: they are in this user's
  /// database, and go out the next time this user syncs.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await sync.close();
    await db.close();
    log(LogTopic.session, '$userId closed $databaseName');
  }
}
