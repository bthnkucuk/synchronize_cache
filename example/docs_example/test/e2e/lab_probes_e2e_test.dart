/// The Sync lab's probes (`P…`) against the demo's real backend — this
/// repository's `example/backend`, started with `dart_frog dev` on a free
/// port — the way the lab runs them: each as a user made up for the run, on
/// a scratch database; the databases a probe opens besides it are in
/// memory, with its statement probe on them. Every outcome is printed the
/// way the lab logs it: `[scenario] P4 PASS in 312 ms — …`. The rest of the
/// lab's lists — the Sync list's other scenarios, Search, Users and the
/// Tables page's — are `lab_scenarios_e2e_test.dart`'s.
///
/// Tagged `e2e`, which `dart_test.yaml` skips in the default run. From
/// `example/docs_example`:
///
///     fvm flutter test --run-skipped --tags e2e test/e2e/lab_probes_e2e_test.dart
///
/// Needs `dart_frog` on the PATH (`dart pub global activate dart_frog_cli`).
/// `dart_frog dev` regenerates the backend's `.dart_frog/server.dart`,
/// which git tracks.
@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/backend_server.dart';
import '../helpers/probe_findings.dart';
import '../helpers/scenario_database.dart';

void main() {
  // What the app runs in: P28's wake listener follows the app's lifecycle
  // through the binding. `setUpAll` takes away the HTTP layer it installs.
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = BackendServer(
    backendPath: BackendServer.pathFrom(Directory.current.path),
  );
  final scratch = AppDatabase(NativeDatabase.memory());
  late ScenarioRunner runner;

  setUpAll(() async {
    // Real requests, to a real server: whatever a test binding put in
    // front of dart:io's HttpClient goes.
    HttpOverrides.global = null;
    await server.start();
    runner = ScenarioRunner(
      db: scratch,
      backendUrl: '${server.baseUrl}',
      wipe: wipeScenarioDatabase,
      openDatabase: openScenarioTestDatabase,
    );
  });

  tearDownAll(() async {
    await server.stop();
    await scratch.close();
  });

  const findings = probeFindings;
  for (final probe in syncScenarios.where((s) => s.id.startsWith('P'))) {
    final finding = findings.containsKey(probe.id);
    test('${probe.id} ${finding ? 'fails as the finding it is' : 'passes'}: '
        '${probe.title}', () async {
      final watch = Stopwatch()..start();
      final outcome = await runner.run(probe);
      stdout.writeln(
        '[scenario] ${probe.id} ${outcome.passed ? 'PASS' : 'FAIL'} in '
        '${watch.elapsedMilliseconds} ms — ${outcome.details}',
      );

      expectProbe(probe, outcome, findings: findings);
    });
  }
}
