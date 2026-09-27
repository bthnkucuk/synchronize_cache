@Tags(['e2e'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/database/device_database.dart';
import 'package:todo_advanced_frontend/scenarios/scenario.dart';
import 'package:todo_advanced_frontend/scenarios/user_lab.dart';
import 'package:todo_advanced_frontend/scenarios/user_scenarios.dart';

import '../helpers/backend_server.dart';

/// The user scenarios U1–U5, run the way the Sync lab runs them — through
/// the app's session switch, against a real backend — with the databases in
/// a temporary directory instead of the platform's storage.
///
/// Files, not memory: a switch closes a user's database and switching back
/// opens it again, which is exactly what has to be kept.
void main() {
  late BackendServer server;
  late Directory files;
  late String token;

  String backendPath() {
    final current = Directory.current.path;
    return current.endsWith('frontend')
        ? '$current/../backend'
        : '$current/example/todo_advanced/backend';
  }

  setUpAll(() async {
    server = BackendServer(backendPath: backendPath());
    await server.start();
    final auth = AuthClient(backendUrl: server.baseUrl);
    token = await auth.login('e2e');
    auth.close();
  });

  tearDownAll(() => server.stop());

  setUp(() => files = Directory.systemTemp.createTempSync('user_scenarios'));

  tearDown(() => files.deleteSync(recursive: true));

  File file(String name) => File('${files.path}/$name.sqlite');

  UserLab lab(ScenarioContext ctx) => UserLab.open(
    ctx,
    openDatabase: (name) => AppDatabase(NativeDatabase(file(name))),
    deviceDatabase: DeviceDatabase(NativeDatabase.memory()),
    deleteDatabase: (name) async {
      if (file(name).existsSync()) file(name).deleteSync();
    },
  );

  for (final scenario in userScenarios(openLab: lab)) {
    test('${scenario.id}: ${scenario.title}', () async {
      final scratch = AppDatabase(NativeDatabase.memory());
      addTearDown(scratch.close);

      final outcome = await scenario.run(
        ScenarioContext(
          db: scratch,
          backendUrl: server.baseUrl.toString(),
          user: 'e2e',
          token: token,
        ),
      );

      expect(outcome.passed, isTrue, reason: outcome.details);
      // The run forgot its users: their databases are gone.
      expect(files.listSync(), isEmpty);
    });
  }
}
