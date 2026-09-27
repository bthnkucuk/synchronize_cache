@Tags(['e2e'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/scenarios/scenario.dart';
import 'package:todo_advanced_frontend/scenarios/sync_scenarios.dart';

import '../helpers/backend_server.dart';

/// The sync scenarios, run the way the Sync lab runs them — each as a user
/// made up for the run — against a real backend on which alice, the user
/// of the app, has data of her own.
///
/// They used to run as the signed-in user, and wrote into her data: every
/// one of them has to pass as somebody else, and alice's todos and notes on
/// the server have to be exactly what they were after each.
void main() {
  late BackendServer server;
  late AuthClient auth;
  late String alice;
  late AppDatabase scratch;
  late ScenarioRunner runner;

  /// What the server holds for alice, tombstones included.
  late List<Object?> before;

  String backendPath() {
    final current = Directory.current.path;
    return current.endsWith('frontend')
        ? '$current/../backend'
        : '$current/example/todo_advanced/backend';
  }

  /// The todos and the notes the server holds for [token]'s user,
  /// tombstones included.
  Future<List<Object?>> onServer(String token) async => [
    for (final kind in ['todos', 'notes'])
      (jsonDecode(
        (await http.get(
          server.baseUrl.replace(
            path: '/$kind',
            queryParameters: {'includeDeleted': 'true', 'limit': '1000'},
          ),
          headers: {'Authorization': 'Bearer $token'},
        )).body,
      ) as Map<String, dynamic>)['items'],
  ];

  Future<List<Object?>> aliceOnServer() => onServer(alice);

  setUpAll(() async {
    server = BackendServer(backendPath: backendPath());
    await server.start();
    auth = AuthClient(backendUrl: server.baseUrl);
    alice = await auth.login('alice');
    // Her data, written the way her app writes it.
    for (final (kind, id, title) in [
      ('todos', 'alice-todo-1', 'Buy milk'),
      ('todos', 'alice-todo-2', 'Call Ann'),
      ('notes', 'alice-note-1', 'Groceries'),
    ]) {
      final response = await http.put(
        server.baseUrl.replace(path: '/$kind/$id'),
        headers: {
          'Authorization': 'Bearer $alice',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'title': title}),
      );
      expect(response.statusCode, 200, reason: response.body);
    }
    before = await aliceOnServer();

    scratch = AppDatabase(NativeDatabase.memory());
    runner = ScenarioRunner(
      db: scratch,
      backendUrl: server.baseUrl.toString(),
      wipe: wipeScenarioDatabase,
      auth: auth,
    );
  });

  tearDownAll(() async {
    await scratch.close();
    auth.close();
    await server.stop();
  });

  // P1, P3 and D1 open databases of their own by name, which takes the
  // platform's storage; every other one runs on the scratch database here.
  const needPlatformStorage = {'P1', 'P3', 'D1'};

  for (final scenario in syncScenarios) {
    if (needPlatformStorage.contains(scenario.id)) continue;

    test('${scenario.id} passes as a user of its own, and leaves alice\'s '
        'data as it was', () async {
      final outcome = await runner.run(scenario);

      expect(outcome.passed, isTrue, reason: outcome.details);
      expect(await aliceOnServer(), before);
      expect(runner.user, matches(RegExp(r'^scenario-[0-9a-f]{6}$')));
      // Nothing of the run is left on the server either.
      expect(await onServer(await auth.login(runner.user!)), [[], []]);
    });
  }
}
