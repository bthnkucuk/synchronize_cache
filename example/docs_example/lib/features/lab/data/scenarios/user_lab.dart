import 'dart:convert';

import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A device of its own for the user scenarios, with users of its own —
/// todo_advanced's `UserLab`, over the app's [SessionCubit].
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
  );

  /// Opens the scenario device against [ctx]'s backend, through [ctx]'s
  /// client when it has one.
  ///
  /// The databases are the platform's, like the app's, unless a test hands
  /// in [openDatabase], [deviceDatabase] and [deleteDatabase] for a
  /// directory of its own.
  static UserLab open(
    ScenarioContext ctx, {
    AppDatabase Function(String name)? openDatabase,
    DeviceDatabase? deviceDatabase,
    Future<void> Function(String name)? deleteDatabase,
  }) {
    final backendUrl = Uri.parse(ctx.backendUrl);
    final client = RecordingClient(maxRequests: 400, inner: ctx.client);
    final auth = AuthClient(backendUrl: backendUrl, client: client);
    const device = Device('SCENARIO');
    final deviceDb =
        deviceDatabase ??
        DeviceDatabase.open(name: device.settingsDatabaseName);
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: device,
      auth: auth,
      openDatabase: openDatabase,
      client: client,
      // No wake-up may start a pull in the middle of what is measured.
      liveUpdates: false,
    );
    return UserLab._(
      backendUrl,
      client,
      auth,
      device,
      deviceDb,
      SessionCubit(
        device: device,
        settings: DeviceSettings(deviceDb),
        openSession: (userId) => Session.open(environment, userId: userId),
        deleteDatabase: deleteDatabase,
        // No screens to wait for.
        releaseScreens: () async {},
      ),
    );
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

  final List<String> _users = [];

  /// A user nobody has used before, named after [name]: `alice-3f9a1c`.
  String newUser(String name) {
    final userId = '$name-${_uuid.v4().substring(0, 6)}';
    _users.add(userId);
    return userId;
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
