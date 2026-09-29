import 'dart:async';
import 'dart:convert';

import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/database_files.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _uuid = Uuid();

/// A device of its own for the user scenarios, with users of its own —
/// the earlier demo's `UserLab`, over the app's [SessionCubit].
///
/// Switching goes through the app's [SessionCubit] and [Session] — the same
/// close, open and sign-in the user sheet sets off — but on the scenario
/// device `SCENARIO` and for users made up for the run, so the signed-in
/// user's data is never touched and two runs never meet. Every request goes
/// through one [RecordingClient], which is the evidence; [close] forgets the
/// users again, which deletes their databases.
final class UserLab {
  new _(
    this.backendUrl,
    this.client,
    this.auth,
    this.device,
    this._deviceDb,
    this.sessions,
    this.environment,
    this._deleteDatabase,
  );

  /// The scenario device's id — a second device of the same run is
  /// `SCENARIO2`.
  static const deviceId = 'SCENARIO';

  /// Opens the scenario device — [device], `SCENARIO` unless a scenario
  /// needs a second one — against [ctx]'s backend, through [ctx]'s client
  /// when it has one.
  ///
  /// The databases are the platform's, like the app's, unless a test hands
  /// in [openDatabase], [deviceDatabase] and [deleteDatabase] for a
  /// directory of its own. With [liveUpdates] its sessions follow the
  /// backend's `/ws` like the app's — through [connectLiveFeed] when given
  /// (a test's fake), the platform's socket otherwise — and every socket is
  /// counted ([sockets]); without, no wake-up can start a pull in the
  /// middle of what is measured.
  static UserLab open(
    ScenarioContext ctx, {
    AppDatabase Function(String name)? openDatabase,
    DeviceDatabase? deviceDatabase,
    Future<void> Function(String name)? deleteDatabase,
    String device = deviceId,
    bool liveUpdates = false,
    WebSocketChannel Function(Uri url)? connectLiveFeed,
  }) {
    final backendUrl = Uri.parse(ctx.backendUrl);
    final client = RecordingClient(maxRequests: 400, inner: ctx.client);
    final auth = AuthClient(backendUrl: backendUrl, client: client);
    final scenarioDevice = Device(device);
    final deviceDb =
        deviceDatabase ??
        DeviceDatabase.open(name: scenarioDevice.settingsDatabaseName);
    final sockets = SocketCount();
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: scenarioDevice,
      auth: auth,
      openDatabase: openDatabase,
      client: client,
      liveUpdates: liveUpdates,
      connectLiveFeed: liveUpdates
          ? (url) => sockets.connect(url, connectLiveFeed ?? openLiveFeedSocket)
          : null,
    );
    return UserLab._(
      backendUrl,
      client,
      auth,
      scenarioDevice,
      deviceDb,
      SessionCubit(
        device: scenarioDevice,
        settings: DeviceSettings(deviceDb),
        openSession: (userId) => Session.open(environment, userId: userId),
        deleteDatabase: deleteDatabase,
        // No screens to wait for.
        releaseScreens: () async {},
      ),
      environment,
      deleteDatabase,
    )..sockets = sockets;
  }

  final Uri backendUrl;

  /// Every request of every session of the run.
  final RecordingClient client;

  final AuthClient auth;

  /// The scenario device.
  final Device device;

  final DeviceDatabase _deviceDb;

  /// The switch under test.
  final SessionCubit sessions;

  /// What the device's sessions are opened with.
  final SessionEnvironment environment;

  final Future<void> Function(String name)? _deleteDatabase;

  /// The live feed's sockets the device's sessions opened and closed.
  SocketCount sockets = SocketCount();

  final List<String> _users = [];

  /// The database [userId] has on this device, opened again — to see what
  /// is left in it after a session closed, or after the user was
  /// forgotten. A forgotten user's opens empty; the caller closes it, and
  /// [dropDatabase]s it again when it should not stay.
  AppDatabase openDatabaseOf(String userId) =>
      environment.openDatabase(device.databaseNameFor(userId));

  /// Deletes [userId]'s database on this device — after [openDatabaseOf]
  /// made one again.
  Future<void> dropDatabase(String userId) async {
    final name = device.databaseNameFor(userId);
    final delete = _deleteDatabase;
    if (delete != null) {
      await delete(name);
    } else {
      await deleteDatabaseNamed(name);
    }
  }

  /// A user nobody has used before, named after [name]: `alice-3f9a1c`.
  String newUser(String name) {
    final userId = '$name-${_uuid.v4().substring(0, 6)}';
    _users.add(userId);
    return userId;
  }

  /// [userId], made up on another device of the run: this device forgets
  /// them too when it closes.
  void knows(String userId) {
    if (!_users.contains(userId)) _users.add(userId);
  }

  /// The user of the `Authorization` header [request] carried, among the
  /// [tokens] given — `null` for none of them.
  static String? userOf(http.BaseRequest request, Map<String, String> tokens) {
    final header = request.headers['Authorization'] ?? '';
    final token = header.startsWith('Bearer ') ? header.substring(7) : null;
    return token == null ? null : tokens[token];
  }

  /// Switches to [userId] the way the user sheet does, and returns the
  /// session that is open afterwards.
  Future<Session> switchTo(String userId) async {
    await sessions.signIn(userId);
    final session = sessions.value.session;
    if (session == null || session.userId != userId) {
      throw StateError(
        'Switching to $userId did not open their session: '
        '${sessions.value.message?.localized ?? 'no error reported'}',
      );
    }
    return session;
  }

  /// `GET` [path] with a token of [userId]'s own — what the server holds for
  /// them, whatever the device has.
  Future<http.Response> getAs(String userId, String path) async {
    final token = await auth.login(userId);
    return client.get(
      backendUrl.replace(path: path),
      headers: {'Authorization': 'Bearer $token'},
    );
  }

  /// Arms a `POST /simulate/<what>` hook.
  Future<void> simulate(String what, Map<String, Object?> body) async {
    final response = await client.post(
      backendUrl.replace(path: '/simulate/$what'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (response.statusCode != 200) {
      throw StateError(
        'simulate/$what failed: ${response.statusCode} ${response.body}',
      );
    }
  }

  /// Signs out and forgets every user of the run — their databases on the
  /// scenario device go with them.
  Future<void> close() async {
    try {
      await sessions.signOut();
      for (final user in _users) {
        await sessions.forget(user);
      }
    } finally {
      await sessions.close();
      await _deviceDb.close();
      auth.close();
      client.close();
    }
  }
}

/// The live feed's sockets of a device: how many its sessions opened, and
/// how many of them were closed again — by the session that opened it, or
/// by the server.
final class SocketCount {
  int opened = 0;
  int closed = 0;

  /// How many are open now.
  int get stillOpen => opened - closed;

  /// Opens a socket to [url] with [connect], counted.
  WebSocketChannel connect(
    Uri url,
    WebSocketChannel Function(Uri url) connect,
  ) {
    opened++;
    return _Counted(connect(url), () => closed++);
  }
}

/// A socket that says when it was closed, once. What the live feed does
/// not use of a channel — the stream channel's transforms — is not here.
final class _Counted implements WebSocketChannel {
  new(this._inner, this._onClosed);

  final WebSocketChannel _inner;
  final void Function() _onClosed;
  bool _told = false;

  void _close() {
    if (_told) return;
    _told = true;
    _onClosed();
  }

  @override
  Stream<dynamic> get stream => _inner.stream.transform(
    StreamTransformer.fromHandlers(
      handleDone: (sink) {
        _close();
        sink.close();
      },
    ),
  );

  @override
  WebSocketSink get sink => _CountedSink(_inner.sink, _close);

  @override
  Future<void> get ready => _inner.ready;

  @override
  int? get closeCode => _inner.closeCode;

  @override
  String? get closeReason => _inner.closeReason;

  @override
  String? get protocol => _inner.protocol;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _CountedSink implements WebSocketSink {
  new(this._inner, this._onClose);

  final WebSocketSink _inner;
  final void Function() _onClose;

  @override
  void add(dynamic data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<dynamic> stream) => _inner.addStream(stream);

  @override
  Future<void> close([int? closeCode, String? closeReason]) {
    _onClose();
    return _inner.close(closeCode, closeReason);
  }

  @override
  Future<void> get done => _inner.done;
}
