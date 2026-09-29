import 'dart:io';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario_scratch.dart';
import 'package:docs_example/features/lab/data/scenarios/scratch_reset.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/test_database.dart';

/// QA round 3's N1: the Search list, run the way its page runs it — one
/// runner, one scratch database for every scenario and every run — broke
/// itself. SR-1 emptied the notes' index of every user in the scratch
/// database, and every scenario after it met another run's damaged FTS5
/// table: 10 of 15 the first time, 1 of 15 from then on.
void main() {
  late Directory files;

  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);
  setUp(() => files = Directory.systemTemp.createTempSync('search_twice'));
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

  test('the Search list run twice in a row on one scratch database passes '
      'every scenario both times', () async {
    final backend = FakeBackend()..delaysForReal = true;
    final scratch = createTestDatabase();
    final lines = <String>[];
    final scenarios = searchScenariosWith(openLab: lab);
    final runner = ScenariosCubit(
      scenarios: scenarios,
      runner: ScenarioRunner(
        db: scratch,
        backendUrl: 'http://backend.test',
        wipe: wipeSearchScenarioDatabase,
        client: backend.client,
      ),
      db: scratch,
      name: 'search',
      log: lines.add,
    );
    addTearDown(runner.close);

    await runner.runAll();
    final first = lines.last;
    await runner.runAll();
    final second = lines.last;

    for (final line in lines) {
      if (line.contains(' FAIL ')) printOnFailure(line);
    }
    final all = scenarios.length;
    expect(first, '[scenarios] search: $all passed, 0 failed of $all');
    expect(second, '[scenarios] search: $all passed, 0 failed of $all');
  }, timeout: const Timeout(Duration(minutes: 6)));

  // QA round 4, part 1.2 — not done in the browser (the session's
  // permission layer refused the click on "Reset the scratch database…"):
  // the list twice, the reset, and the list a third time. As the page and
  // the dialog do it: the session's scratch database of the list
  // (`ScenarioScratch.of('search')`), the page's runner over it taking its
  // turn (`exclusive`), and the dialog's reset — `reset()`, in its turn.
  // Its button and dialog route are `scenario_reset_test`'s.
  test('the Search list twice, "Reset the scratch database…", and a third '
      'time: every scenario passes each time, and the reset empties what the '
      'runs left', () async {
    final backend = FakeBackend()..delaysForReal = true;
    final scratch = ScenarioScratch(
      (name) => AppDatabase(NativeDatabase(file(name))),
    );
    addTearDown(scratch.close);
    final list = scratch.of('search');
    final lines = <String>[];
    final scenarios = searchScenariosWith(openLab: lab);
    final runner = ScenariosCubit(
      scenarios: scenarios,
      runner: ScenarioRunner(
        db: list.db,
        backendUrl: 'http://backend.test',
        wipe: wipeSearchScenarioDatabase,
        client: backend.client,
      ),
      name: 'search',
      exclusive: list.exclusive,
      log: lines.add,
    );
    addTearDown(runner.close);
    final all = scenarios.length;
    final passed = '[scenarios] search: $all passed, 0 failed of $all';

    await runner.runAll();
    expect(lines.last, passed, reason: 'the first run');
    await runner.runAll();
    expect(lines.last, passed, reason: 'the second run');

    final done = await list.reset();
    expect(done.tables, greaterThan(0), reason: 'the tables emptied');
    final left = await list.db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE 'global_search%'",
        )
        .get();
    expect(left, isEmpty, reason: 'no index table of a run left');
    expect(await list.db.select(list.db.todos).get(), isEmpty);

    await runner.runAll();
    for (final line in lines) {
      if (line.contains(' FAIL ')) printOnFailure(line);
    }
    expect(lines.last, passed, reason: 'the third run, after the reset');
  }, timeout: const Timeout(Duration(minutes: 9)));

  /// The database QA's browsers kept: an earlier run's user with a notes
  /// index whose data blocks the SR-1 of that version emptied with SQL —
  /// reproduced here the way it did it, to have that database. On it no
  /// engine of any user could start again (N1's crash), until package round
  /// C: another user's damaged table no longer stands in anybody's way. It
  /// stays, though — a made-up user signs in never again, and nobody
  /// repairs it —: the reset drops it, and the list runs on it as on a new
  /// one.
  test('a scratch database the SR-1 of QA round 3 damaged: another user '
      'starts on it, the reset drops the damaged table, and the list passes '
      'on it', () async {
    final scratch = createTestDatabase();
    addTearDown(scratch.close);
    await scratch
        .into(scratch.notes)
        .insert(
          Note(
            id: 'n1',
            userId: 'scenario-0ld0ld',
            title: 'Lantern repair notes',
            updatedAt: DateTime.utc(2026, 9, 29),
          ).toInsertable(),
        );
    final earlier = SearchEngine<AppDatabase>(
      db: scratch,
      tables: [scratch.todos, scratch.notes],
    );
    await earlier.start(userId: 'scenario-0ld0ld');
    await earlier.indexNow();
    await earlier.stop();
    earlier.dispose();
    final damaged = await scratch
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE "
          r"'global\_search\_\_notes\_\_%\_data' ESCAPE '\'",
        )
        .get();
    expect(damaged, hasLength(1));
    await scratch.customStatement(
      'DELETE FROM "${damaged.single.read<String>('name')}"',
    );

    // N1's crash — another user's engine wrote a setting into every
    // user's table on start() — is gone with package round C.
    final next = SearchEngine<AppDatabase>(
      db: scratch,
      tables: [scratch.todos, scratch.notes],
    );
    await next.start(userId: 'scenario-new');
    await next.stop();
    next.dispose();

    final done = await resetScratchDatabase(scratch);
    expect(done.indexTables, greaterThanOrEqualTo(1));
    final left = await scratch
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE 'global_search%'",
        )
        .get();
    expect(left, isEmpty);

    final backend = FakeBackend()..delaysForReal = true;
    final lines = <String>[];
    final scenarios = searchScenariosWith(openLab: lab);
    final runner = ScenariosCubit(
      scenarios: scenarios,
      runner: ScenarioRunner(
        db: scratch,
        backendUrl: 'http://backend.test',
        wipe: wipeSearchScenarioDatabase,
        client: backend.client,
      ),
      name: 'search',
      log: lines.add,
    );
    addTearDown(runner.close);
    await runner.runAll();
    for (final line in lines) {
      if (line.contains(' FAIL ')) printOnFailure(line);
    }
    expect(
      lines.last,
      '[scenarios] search: ${scenarios.length} passed, 0 failed of '
      '${scenarios.length}',
    );
  }, timeout: const Timeout(Duration(minutes: 6)));
}
