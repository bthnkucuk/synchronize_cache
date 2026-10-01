/// Every list of the lab against the demo's real backend — this
/// repository's `example/backend`, started with `dart_frog dev` on a free
/// port — and every scenario has to pass: the Sync lab's, the Search lab's,
/// the Users lab's and the Tables page's. What the four end-to-end tests of
/// the earlier demo's frontend checked against its backend — conflicts,
/// data integrity, its sync and its user scenarios — the lists check now,
/// and this is their run against the real server. The Sync list's probes
/// (`P…`) are `lab_probes_e2e_test.dart`'s; everything else of every list
/// is here.
///
/// Each list runs the way its page runs it (`ScenariosCubit.of`): on its
/// scratch database, `docs_example_scenarios_<list>`, emptied by the list's
/// own wipe before every run, and every run as a user made up for it
/// ([ScenarioRunner]). The lists are the app's, as they are: D1 opens its
/// second device's database, SR-2 and the user scenarios open the scenario
/// devices' databases where the app opens them, and a scenario of live
/// updates follows `/ws` through the platform's socket. Only where the
/// platform keeps databases is the test's: `path_provider` answers a
/// temporary directory ([_TemporaryPaths]); and what the platform says of
/// the network — online — under the demo's own platform, installed as
/// bootstrap installs it (`installDemoNetwork`: L5 drops it and brings it
/// back). Every outcome is printed the way the lab logs it:
/// `[scenario] K1-2 PASS in 312 ms — …`.
///
/// Nothing of anybody else's may change: a bystander signs in before the
/// first scenario — so the user a `/simulate/*` hook that names nobody acts
/// for — with records of their own ([_Bystander]), and holds exactly those
/// after every scenario. And a run forgets the users it made up: none of
/// their databases is left on the scenario devices.
///
/// Tagged `e2e`, which `dart_test.yaml` skips in the default run. From
/// `example/docs_example`:
///
///     fvm flutter test --run-skipped --tags e2e test/e2e/lab_scenarios_e2e_test.dart
///
/// Needs `dart_frog` on the PATH (`dart pub global activate dart_frog_cli`).
/// `dart_frog dev` regenerates the backend's `.dart_frog/server.dart`,
/// which git tracks.
@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario_scratch.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/table_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/user_scenarios.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../helpers/backend_server.dart';
import '../helpers/fake_network.dart';

void main() {
  // What the app runs in: a session's live feed follows the app's lifecycle
  // through the binding. `setUpAll` takes away the HTTP layer it installs.
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = BackendServer(
    backendPath: BackendServer.pathFrom(Directory.current.path),
  );
  // The session's scratch databases, as the session opens them.
  final scratch = ScenarioScratch((name) => AppDatabase.open(name: name));
  // Made in `setUpAll`: the default run, which skips these tests, runs
  // neither it nor `tearDownAll`.
  late Directory storage;
  _Bystander? bystander;

  setUpAll(() async {
    // Real requests, to a real server: whatever a test binding put in
    // front of dart:io's HttpClient goes.
    HttpOverrides.global = null;
    storage = Directory.systemTemp.createTempSync('lab_scenarios_e2e');
    PathProviderPlatform.instance = _TemporaryPaths(storage.path);
    // The VM has no connectivity plugin: a platform that says online, with
    // the demo's over it, as bootstrap installs it over the plugin's.
    installDemoNetwork();
    await server.start();
    bystander = await _Bystander.signIn(server.baseUrl);
  });

  tearDownAll(() async {
    await scratch.close();
    bystander?.close();
    await server.stop();
    storage.deleteSync(recursive: true);
  });

  /// The databases of users of the scenario devices (`SCENARIO`,
  /// `SCENARIO2`) that are still there — not the devices' own.
  List<String> usersLeft() => [
    for (final file in storage.listSync())
      if (RegExp(r'^docs_example_scenario2?_[a-z0-9]')
          .hasMatch(file.uri.pathSegments.last))
        file.uri.pathSegments.last,
  ];

  // The lists as their pages build them.
  final lists = <(String, List<Scenario>, Future<void> Function(AppDatabase))>[
    (
      'sync',
      [
        for (final scenario in syncScenarios)
          if (!scenario.id.startsWith('P')) scenario,
      ],
      wipeScenarioDatabase,
    ),
    ('search', searchScenarios, wipeSearchScenarioDatabase),
    // They open sessions of made-up users on a device of their own; the
    // scratch database is not theirs.
    ('users', userScenarios(), (_) async {}),
    ('tables', tableScenarios, wipeTableScenarioDatabase),
  ];

  for (final (list, scenarios, wipe) in lists) {
    group('the $list list', () {
      late ScenarioRunner runner;

      setUpAll(() {
        runner = ScenarioRunner(
          db: scratch.of(list).db,
          backendUrl: '${server.baseUrl}',
          wipe: wipe,
        );
      });

      tearDownAll(() => runner.close());

      for (final scenario in scenarios) {
        test('${scenario.id} passes: ${scenario.title}', () async {
          final watch = Stopwatch()..start();
          final outcome = await runner.run(scenario);
          stdout.writeln(
            '[scenario] ${scenario.id} ${outcome.passed ? 'PASS' : 'FAIL'} '
            'in ${watch.elapsedMilliseconds} ms — ${outcome.details}',
          );

          expect(outcome.passed, isTrue, reason: outcome.details);
          expect(
            await bystander!.onServer(),
            bystander!.before,
            reason: '${scenario.id} changed what somebody else holds',
          );
          expect(
            usersLeft(),
            isEmpty,
            reason: '${scenario.id} left the databases of users it made up',
          );
        });
      }
    });
  }
}

/// Somebody who uses the backend while the scenarios run: signed in before
/// them, with a record of each shape — the demo's two kinds, a kind of the
/// cases, a checklist with an item — and nothing armed.
///
/// Their todo is overdue: `/simulate/complete` that names nobody completes
/// the overdue todos of the first user that signed in, which is theirs.
final class _Bystander {
  new _(this._backendUrl, this._client, this._token);

  /// Signs the bystander in on [backendUrl] and writes their records.
  static Future<_Bystander> signIn(Uri backendUrl) async {
    final client = http.Client();
    final auth = AuthClient(backendUrl: backendUrl, client: client);
    final bystander = _Bystander._(
      backendUrl,
      client,
      await auth.login('bystander'),
    );
    for (final (kind, id, fields) in _records) {
      final response = await client.put(
        backendUrl.replace(path: '/$kind/$id'),
        headers: {
          ...bystander._authorization,
          'Content-Type': 'application/json',
        },
        body: jsonEncode(fields),
      );
      expect(response.statusCode, 200, reason: response.body);
    }
    bystander.before = await bystander.onServer();
    return bystander;
  }

  static const _records = [
    (
      'todos',
      'bystander-todo',
      {'title': 'Renew the passport', 'due_date': '2026-01-01T00:00:00.000Z'},
    ),
    ('notes', 'bystander-note', {'title': 'Groceries', 'body': 'Milk'}),
    ('tags', 'bystander-tag', {'name': 'home'}),
    ('checklists', 'bystander-checklist', {'title': 'Trip'}),
    (
      'checklist_items',
      'bystander-item',
      {
        'title': 'Tickets',
        'checklist_id': 'bystander-checklist',
        'position': 1,
      },
    ),
  ];

  /// Every kind of the backend.
  static const _kinds = [
    'todos',
    'notes',
    'tags',
    'preferences',
    'progress',
    'counters',
    'labels',
    'checklists',
    'checklist_items',
    'readings',
  ];

  final Uri _backendUrl;
  final http.Client _client;
  final String _token;

  /// What [onServer] said once the records were written.
  late final Map<String, Object?> before;

  Map<String, String> get _authorization => {'Authorization': 'Bearer $_token'};

  /// What the server holds of the bystander's: their records of every kind,
  /// tombstones included, and what they have armed.
  Future<Map<String, Object?>> onServer() async => {
    for (final kind in _kinds)
      kind: await _get('/$kind', {
        'includeDeleted': 'true',
        'limit': '1000',
      }).then((body) => body['items']),
    'armed': await _get('/simulate/state').then((body) => body['armed']),
  };

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final response = await _client.get(
      _backendUrl.replace(path: path, queryParameters: query),
      headers: _authorization,
    );
    expect(response.statusCode, 200, reason: '$path: ${response.body}');
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  void close() => _client.close();
}

/// Where the platform keeps files — the databases `AppDatabase.open` and
/// `DeviceDatabase.open` make, and SQLite's temporary files: [path].
final class _TemporaryPaths extends PathProviderPlatform {
  new(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getTemporaryPath() async => path;
}
