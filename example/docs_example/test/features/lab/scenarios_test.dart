import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/lab/data/scenarios/edge_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/table_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:docs_example/features/lab/data/scenarios/user_scenarios.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/fake_network.dart';
import '../../helpers/probe_findings.dart';
import '../../helpers/scenario_database.dart';
import '../../helpers/socket_io_test_server.dart';
import '../../helpers/test_database.dart';

/// The lab's scenarios, ported from the earlier demo, run the way the lab runs
/// them: the ones that need nothing but a database, and the user scenarios
/// against the backend in memory — the others need the real backend's
/// `/simulate/*` hooks, and are proven against it by hand.
void main() {
  final backendUrl = Uri.parse('http://backend.test');

  group('the runner', () {
    test('every run is a user made up for it, on a wiped scratch database; '
        'what it wrote on the server goes afterwards', () async {
      final backend = FakeBackend();
      final db = createTestDatabase();
      addTearDown(db.close);
      var wiped = 0;
      final runner = ScenarioRunner(
        db: db,
        backendUrl: '$backendUrl',
        wipe: (_) async => wiped++,
        client: backend.client,
      );
      addTearDown(runner.close);
      ScenarioContext? seen;

      final outcome = await runner.run(
        Scenario(
          id: 'T1',
          title: 'Looks around',
          expectation: 'It runs.',
          run: (ctx) async {
            seen = ctx;
            return const ScenarioOutcome.pass('It ran.');
          },
        ),
      );

      expect(outcome.passed, isTrue);
      expect(wiped, 1);
      expect(seen!.user, runner.user);
      expect(seen!.user, matches(RegExp(r'^scenario-[0-9a-f]{6}$')));
      expect(seen!.client, same(backend.client));
      expect(
        [for (final request in backend.requests) request.url.path],
        ['/auth/login', '/reset', '/auth/logout'],
      );
      expect(backend.tokens.values, isNot(contains(seen!.user)));
    });

    test('a scenario that throws fails, with the error', () async {
      final backend = FakeBackend();
      final db = createTestDatabase();
      addTearDown(db.close);
      final runner = ScenarioRunner(
        db: db,
        backendUrl: '$backendUrl',
        wipe: wipeScenarioDatabase,
        client: backend.client,
      );
      addTearDown(runner.close);

      final outcome = await runner.run(
        Scenario(
          id: 'T2',
          title: 'Throws',
          expectation: 'Nothing.',
          run: (_) => throw StateError('boom'),
        ),
      );

      expect(outcome.passed, isFalse);
      expect(outcome.details, 'Scenario crashed: Bad state: boom');
    });
  });

  group('sync scenarios that need no server', () {
    for (final id in ['K1-3', 'K1-7']) {
      test('$id passes', () async {
        final db = createTestDatabase();
        addTearDown(db.close);
        final scenario = syncScenarios.singleWhere((s) => s.id == id);

        final outcome = await scenario.run(
          ScenarioContext(
            db: db,
            backendUrl: 'http://localhost:0',
            user: 'alice',
            token: 'unused',
          ),
        );

        expect(outcome.passed, isTrue, reason: outcome.details);
      });
    }
  });

  /// The probes (`P…`), run the way the lab runs them — each as a user of
  /// its own — against the backend in memory, which waits out an armed
  /// delay as the demo's does. The databases a probe opens besides the
  /// scratch one are in memory too, with its statement probe on them. The
  /// ones that are engine findings fail, as `probeFindings` says they do;
  /// `test/e2e/lab_probes_e2e_test.dart` runs them all against the demo's
  /// backend.
  group('the sync probes', () {
    final probes = syncScenarios.where(
      (s) => s.id.startsWith('P') && !probesOfTheRealBackend.contains(s.id),
    );
    for (final probe in probes) {
      final finding = probeFindings.containsKey(probe.id);
      test(
        '${probe.id} ${finding ? 'fails as the engine finding it is' : 'passes'}: '
        '${probe.title}',
        () async {
          final backend = FakeBackend()..delaysForReal = true;
          final db = createTestDatabase();
          addTearDown(db.close);
          final runner = ScenarioRunner(
            db: db,
            backendUrl: '$backendUrl',
            wipe: wipeScenarioDatabase,
            client: backend.client,
            openDatabase: openScenarioTestDatabase,
          );
          addTearDown(runner.close);

          final outcome = await runner.run(probe);

          // The evidence is the point of a probe: every number it measured.
          printOnFailure('${probe.id}: ${outcome.details}');
          expectProbe(probe, outcome);
        },
      );
    }
  });

  test('S8 passes: the channels come from the data, and a #tag narrows the '
      'search', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final s8 = searchScenarios.singleWhere((scenario) => scenario.id == 'S8');

    final outcome = await s8.run(
      ScenarioContext(
        db: db,
        backendUrl: 'http://localhost:0',
        user: 'alice',
        token: 'unused',
      ),
    );

    expect(outcome.passed, isTrue, reason: outcome.details);
    expect(
      outcome.details,
      contains('scopesOf(messages) is [destek, duyurular, random]'),
    );
  });

  /// The labs round's search scenarios — SR-1 to SR-3 and S9 to S12 — run
  /// the way the Search lab runs them, against the backend in memory. SR-2
  /// switches users on a scenario device of its own, its databases in a
  /// temporary directory.
  group('the search scenarios of the labs round', () {
    late Directory files;

    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);
    setUp(() => files = Directory.systemTemp.createTempSync('search_lab'));
    tearDown(() => files.deleteSync(recursive: true));

    File file(String name) => File('${files.path}/$name.sqlite');

    UserLab lab(
      ScenarioContext ctx, {
      String device = UserLab.deviceId,
      bool liveUpdates = false,
    }) => UserLab.open(
      ctx,
      openDatabase: (name) => AppDatabase(NativeDatabase(file(name))),
      deviceDatabase: DeviceDatabase(NativeDatabase.memory()),
      deleteDatabase: (name) async {
        if (file(name).existsSync()) file(name).deleteSync();
      },
      device: device,
    );

    for (final id in ['SR-1', 'SR-2', 'SR-3', 'S9', 'S10', 'S11', 'S12']) {
      test('$id passes', () async {
        final backend = FakeBackend()..delaysForReal = true;
        final db = createTestDatabase();
        addTearDown(db.close);
        final runner = ScenarioRunner(
          db: db,
          backendUrl: '$backendUrl',
          wipe: wipeSearchScenarioDatabase,
          client: backend.client,
        );
        addTearDown(runner.close);
        final scenario = searchScenariosWith(openLab: lab)
            .singleWhere((s) => s.id == id);

        final outcome = await runner.run(scenario);

        printOnFailure('$id: ${outcome.details}');
        expect(outcome.passed, isTrue, reason: outcome.details);
      });
    }
  });

  /// The Tables page's scenarios — the relations of the checklists (R1–R5),
  /// giving up on old label edits (W9) and the transport of the readings
  /// (T1–T3) — run the way the page runs them, against the backend in
  /// memory. T3 waits the two seconds the server's Retry-After asks for.
  group('the table scenarios', () {
    for (final scenario in tableScenarios) {
      test('${scenario.id} passes: ${scenario.title}', () async {
        final backend = FakeBackend()..delaysForReal = true;
        final db = createTestDatabase();
        addTearDown(db.close);
        final runner = ScenarioRunner(
          db: db,
          backendUrl: '$backendUrl',
          wipe: wipeTableScenarioDatabase,
          client: backend.client,
        );
        addTearDown(runner.close);

        final outcome = await runner.run(scenario);

        printOnFailure('${scenario.id}: ${outcome.details}');
        expect(outcome.passed, isTrue, reason: outcome.details);
      });
    }
  });

  /// The user scenarios U1–U5, through the app's own session switch,
  /// against the backend in memory — with the databases in a temporary
  /// directory: a switch closes a user's database and switching back opens
  /// it again, which is exactly what has to be kept.
  group('the user scenarios', () {
    late FakeBackend backend;
    late Directory files;

    // The live feed's listener follows the app's lifecycle, through the
    // binding (U9 opens sessions with live updates on).
    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

    setUp(() {
      // An armed delay is waited for, as the demo's backend does.
      backend = FakeBackend()..delaysForReal = true;
      files = Directory.systemTemp.createTempSync('user_scenarios');
    });

    tearDown(() => files.deleteSync(recursive: true));

    File file(String name) => File('${files.path}/$name.sqlite');

    UserLab lab(
      ScenarioContext ctx, {
      String device = UserLab.deviceId,
      bool liveUpdates = false,
    }) => UserLab.open(
      ctx,
      openDatabase: (name) => AppDatabase(NativeDatabase(file(name))),
      deviceDatabase: DeviceDatabase(NativeDatabase.memory()),
      deleteDatabase: (name) async {
        if (file(name).existsSync()) file(name).deleteSync();
      },
      device: device,
      liveUpdates: liveUpdates,
      // The backend in memory has no /ws: a socket that stays open.
      connectLiveFeed: (_) => FakeFeedChannel(),
    );

    for (final scenario in userScenarios(openLab: lab)) {
      test('${scenario.id} passes: ${scenario.title}', () async {
        final scratch = createTestDatabase();
        addTearDown(scratch.close);
        final auth = AuthClient(backendUrl: backendUrl, client: backend.client);
        final token = await auth.login('lab');

        final outcome = await scenario.run(
          ScenarioContext(
            db: scratch,
            backendUrl: '$backendUrl',
            user: 'lab',
            token: token,
            client: backend.client,
          ),
        );

        expect(outcome.passed, isTrue, reason: outcome.details);
        // The run forgot its users: their databases are gone.
        expect(files.listSync(), isEmpty);
      });
    }
  });

  /// Cases L4 and L5 — the wake listener's two handlers, through a session's
  /// own sync on the scratch database — in the Sync lab's list, run the way
  /// the lab runs them, against the backend in memory: L4 through the real
  /// binding, L5 through the demo's network, installed here over a platform
  /// of the test's as bootstrap installs it over the plugin's.
  group('the handler scenarios', () {
    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

    for (final id in ['L4', 'L5']) {
      test('$id passes, as one of the Sync lab\'s', () async {
        installDemoNetwork();
        final backend = FakeBackend();
        final db = createTestDatabase();
        addTearDown(db.close);
        final runner = ScenarioRunner(
          db: db,
          backendUrl: '$backendUrl',
          wipe: wipeScenarioDatabase,
          client: backend.client,
        );
        addTearDown(runner.close);
        final scenario = syncScenarios.singleWhere((s) => s.id == id);

        final outcome = await runner.run(scenario);

        printOnFailure('$id: ${outcome.details}');
        expect(outcome.passed, isTrue, reason: outcome.details);
      });
    }

    // Case L6: the readings woken over socket.io — the backend's own feed
    // (`SocketIoFeed`), served over the backend in memory, where the run's
    // requests go whatever their host.
    test("L6 passes, as one of the Sync lab's: a refused sign-in renewed "
        'once, and the reading brought by "Live update (socket.io)"', () async {
      final mocked = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = mocked);
      final backend = FakeBackend();
      final server = await SocketIoTestServer.start(backend);
      addTearDown(server.close);
      final db = createTestDatabase();
      addTearDown(db.close);
      final runner = ScenarioRunner(
        db: db,
        backendUrl: '${server.url}',
        wipe: wipeScenarioDatabase,
        client: backend.client,
      );
      addTearDown(runner.close);
      final scenario = syncScenarios.singleWhere((s) => s.id == 'L6');

      final outcome = await runner.run(scenario);

      printOnFailure('L6: ${outcome.details}');
      expect(outcome.passed, isTrue, reason: outcome.details);
      expect(outcome.details, contains('"Live update (socket.io)"'));
      expect(
        backend.tokens.values,
        isNot(contains(runner.user)),
        reason: 'the token it was renewed with is signed out too',
      );
    });

    test("L5 says so when the demo's network is not installed, rather than "
        'waiting for a catch-up that cannot come', () async {
      ConnectivityPlatform.instance = FakeNetworkPlatform();
      final db = createTestDatabase();
      addTearDown(db.close);
      final l5 = syncScenarios.singleWhere((s) => s.id == 'L5');

      final outcome = await l5.run(
        ScenarioContext(
          db: db,
          backendUrl: 'http://localhost:0',
          user: 'alice',
          token: 'unused',
        ),
      );

      expect(outcome.passed, isFalse);
      expect(outcome.details, contains("The demo's network is not installed"));
    });
  });

  /// The edge cases of the app review of 2026-09-28 and the proofs of the
  /// fixes of 2026-09-27 — `edgeScenarios`, at the end of the Sync lab's
  /// list — against the backend in memory, as the lab runs them against the
  /// demo's.
  group('the edge scenarios', () {
    for (final scenario in edgeScenarios) {
      test('${scenario.id} passes: ${scenario.title}', () async {
        final backend = FakeBackend()..delaysForReal = true;
        final db = createTestDatabase();
        addTearDown(db.close);
        final runner = ScenarioRunner(
          db: db,
          backendUrl: '$backendUrl',
          wipe: wipeScenarioDatabase,
          client: backend.client,
        );
        addTearDown(runner.close);

        final outcome = await runner.run(scenario);

        expect(outcome.passed, isTrue, reason: outcome.details);
      });
    }

    test('they are the last of the Sync lab\'s scenarios, with ids of their '
        'own', () {
      final ids = [for (final scenario in syncScenarios) scenario.id];
      expect(ids.sublist(ids.length - edgeScenarios.length), [
        for (final scenario in edgeScenarios) scenario.id,
      ]);
      expect(ids.toSet(), hasLength(ids.length));
    });
  });
}
