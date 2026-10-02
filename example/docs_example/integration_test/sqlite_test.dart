/// SQLite on the device: the library the app's databases open with (the
/// `sqlite3` package's own build — `sqlite3.framework` on iOS,
/// `libsqlite3.so` in the APK on Android), the demo's database at its
/// version with every older one migrated into it, a sync of a few hundred
/// rows, and the search engine's FTS5 over them — what `search_engine`'s
/// `sqlite_version_test` and the app's `test/database/migration_test.dart`
/// check on the Mac's SQLite.
///
/// The last test leaves a session open and a change queued, and writes
/// down what it left — on Android with the app then put away, behind the
/// launcher, so it is killed while away: `sqlite_relaunch_test.dart`, run
/// after this file with the app kept installed, finds it all again after
/// the app was killed.
///
///     fvm flutter test integration_test/sqlite_test.dart \
///       integration_test/sqlite_relaunch_test.dart --no-uninstall -d <udid>
library;

import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/database_files.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:search_engine/search_engine.dart';

import '../test/database/generated_migrations/schema.dart';
import '../test/database/generated_migrations/schema_v1.dart' as v1;
import 'support/kill_marker.dart';
import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  DemoConnectivity.install();

  testWidgets(
    "the SQLite the app's databases open with: 3.45 or newer, FTS5, the "
    'trigram tokenizer that folds diacritics',
    (tester) async {
      final name = 'docs_example_${platformName}_sqlite_probe';
      final db = AppDatabase.open(name: name);
      addTearDown(() async {
        await db.close();
        await deleteDatabaseNamed(name);
      });

      final about = await db
          .customSelect(
            'SELECT sqlite_version() AS version, sqlite_source_id() AS source',
          )
          .getSingle();
      final version = about.read<String>('version');
      final options = [
        for (final row in await db.customSelect('PRAGMA compile_options').get())
          row.read<String>('compile_options'),
      ];
      final journal = (await db.customSelect('PRAGMA journal_mode').getSingle())
          .read<String>('journal_mode');
      await db.customStatement(
        'CREATE VIRTUAL TABLE temp.probe USING '
        "fts5(x, tokenize = 'trigram remove_diacritics 1')",
      );
      await db.customStatement("INSERT INTO temp.probe (x) VALUES ('cag')");
      final found = [
        for (final row
            in await db
                .customSelect(
                  'SELECT x FROM temp.probe WHERE probe MATCH ?',
                  variables: [Variable.withString('çağ')],
                )
                .get())
          row.read<String>('x'),
      ];
      final documents = await getApplicationDocumentsDirectory();
      final file = File('${documents.path}/$name.sqlite');

      say(
        'SQLite $version (${about.read<String>('source')}); FTS5 '
        '${options.contains('ENABLE_FTS5') ? 'compiled in' : 'MISSING'}; '
        'journal $journal; trigram remove_diacritics finds $found for '
        "'çağ'; the file ${file.existsSync() ? 'is' : 'is NOT'} at "
        '${file.path}.',
      );
      expect(_versionNumber(version), greaterThanOrEqualTo(3045000));
      expect(options, contains('ENABLE_FTS5'));
      expect(found, ['cag']);
      expect(file.existsSync(), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    "the demo's database on the device: a new one is version 4, and every "
    'older one is migrated into exactly that',
    (tester) async {
      final verifier = SchemaVerifier(GeneratedHelper());

      final fresh = AppDatabase(NativeDatabase.memory());
      await verifier.migrateAndValidate(fresh, 4);
      await fresh.close();
      for (final from in [1, 2, 3]) {
        final db = AppDatabase(await verifier.startAt(from));
        await verifier.migrateAndValidate(db, 4);
        await db.close();
      }

      // And a file where the app keeps its databases, made by version 1 —
      // phase 1 of the demo — with a change waiting in its outbox, opened
      // the way the app opens it.
      final name = 'docs_example_${platformName}_from_v1';
      await deleteDatabaseNamed(name);
      final documents = await getApplicationDocumentsDirectory();
      final old = v1.DatabaseAtV1(
        NativeDatabase(File('${documents.path}/$name.sqlite')),
      );
      await old
          .into(old.syncOutbox)
          .insert(
            v1.SyncOutboxCompanion.insert(
              opId: 'op-from-v1',
              kind: 'todos',
              entityId: 'todo-from-v1',
              op: 'upsert',
              ts: 1700000000000,
            ),
          );
      await old.close();

      final db = AppDatabase.open(name: name);
      addTearDown(() async {
        await db.close();
        await deleteDatabaseNamed(name);
      });
      await verifier.migrateAndValidate(db, 4);
      final version = (await db.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version');
      final kept = await db
          .customSelect('SELECT op_id FROM sync_outbox')
          .map((row) => row.read<String>('op_id'))
          .get();

      say(
        'Schema: a new database validates as version 4; versions 1, 2 and 3 '
        'migrate into exactly version 4; a version-1 file in Documents opened '
        'by the app is at version $version with its queued change $kept.',
      );
      expect(version, 4);
      expect(kept, ['op-from-v1']);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets('a sync of a few hundred rows, searched on the device', (
    tester,
  ) async {
    final user = testUser('ios-d');
    final session = await openSession(user);
    addTearDown(session.close);
    await session.sync.live.setEnabled(enabled: false);
    final other = await OtherDevice.of(user);
    final stamp = runStamp();

    final seeding = Stopwatch()..start();
    await other.seedTags('bulk-$stamp', 300);
    final titles = ['Çağrı merkezi', 'Crème brûlée', 'Ilık süt'];
    for (var start = 0; start < 120; start += 20) {
      await Future.wait([
        for (var i = start; i < start + 20; i++)
          other.putTodo(
            'bulk-$stamp-todo-$i',
            '${titles[i % titles.length]} $stamp $i',
          ),
      ]);
    }
    seeding.stop();

    final pulling = Stopwatch()..start();
    final stats = await session.sync.service.getChanges();
    pulling.stop();
    final tags = await _count(session.db, 'tags', 'bulk-$stamp-%');
    final todos = await _count(session.db, 'todos', 'bulk-$stamp-todo-%');
    final run = await runOf(session, 'Get changes');

    final indexing = Stopwatch()..start();
    await session.search.indexNow();
    indexing.stop();
    final searched = <String, int>{};
    final took = <String, Duration>{};
    for (final text in ['cagri $stamp', 'creme brulee $stamp', 'ilik $stamp']) {
      final results = await session.search.search(
        SearchQuery(text: text, kinds: const {'todos'}),
      );
      searched[text] = results.totalsByKind['todos'] ?? 0;
      took[text] = results.took;
    }

    say(
      'Sync: the other device wrote 300 tags and 120 todos in '
      '${seeding.elapsedMilliseconds} ms; "Get changes" pulled '
      '${stats.pulled} rows in ${pulling.elapsedMilliseconds} ms '
      '(${run == null ? 'no run' : '${run.pages.length} pages'}); here: '
      '$tags tags, $todos todos.',
    );
    say(
      'Search: indexed in ${indexing.elapsedMilliseconds} ms; '
      '${[for (final text in searched.keys) "'$text' → ${searched[text]} in ${took[text]!.inMicroseconds} µs"].join('; ')}.',
    );
    expect(tags, 300);
    expect(todos, 120);
    expect(searched.values, everyElement(40));
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('before the kill: a session left open with a change queued', (
    tester,
  ) async {
    final user = testUser('ios-d');
    final session = await openSession(user);
    // Not closed: the app is killed with it open.
    await session.sync.live.setEnabled(enabled: false);
    final stamp = runStamp();
    final other = await OtherDevice.of(user);
    await other.seedTags('kill-$stamp', 200);
    await session.sync.service.getChanges();
    await session.search.indexNow();
    final queued = await session.todos.create(
      title: 'Queued before the kill $stamp',
    );
    final waiting = await session.db
        .customSelect(
          'SELECT COUNT(*) AS n FROM sync_outbox WHERE entity_id = ?',
          variables: [Variable.withString(queued.id)],
        )
        .getSingle();

    await KillMarker(
      user: user,
      tagPrefix: 'kill-$stamp-',
      tags: 200,
      queuedTodo: queued.id,
      queuedTitle: queued.title,
    ).write();
    // On Android the app goes away first, as a person leaves it: the
    // launcher in front, the app stopped (`onStop`) — and `flutter test`
    // then kills it there (`am force-stop`), the death of an app that is
    // away. (An `am kill` from the Mac would kill the test before it said
    // how it went.) The app's own case on iOS is the same file stopped in
    // front (`xcrun simctl terminate`).
    var away = 'in front';
    final mac = MacSide.configured;
    if (Platform.isAndroid && mac != null) {
      final lifecycle = LifecycleTape();
      addTearDown(lifecycle.close);
      final left = DateTime.now();
      final home = await mac.key('KEYCODE_HOME');
      final paused = await lifecycle.reached(
        AppLifecycleState.paused,
        after: left,
      );
      away = paused == null
          ? 'NOT away (${home.detail})'
          : 'away behind the launcher (${lifecycle.since(left).join(' → ')})';
    }
    say(
      'Before the kill: 200 tags kill-$stamp-* here, the todo '
      '"${queued.title}" (${queued.id}) queued '
      '(${waiting.read<int>('n')} in the outbox), the session left open, the '
      'app $away. It is stopped next '
      '(${Platform.isAndroid ? 'am force-stop' : 'xcrun simctl terminate'}).',
    );
    expect(waiting.read<int>('n'), 1);
    if (Platform.isAndroid && mac != null) {
      expect(away, startsWith('away'), reason: 'killed while away');
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}

/// The rows of [table] whose id is like [pattern].
Future<int> _count(AppDatabase db, String table, String pattern) async =>
    (await db
            .customSelect(
              'SELECT COUNT(*) AS n FROM $table WHERE id LIKE ?',
              variables: [Variable.withString(pattern)],
            )
            .getSingle())
        .read<int>('n');

/// `X.Y.Z` as SQLite counts it: X*1000000 + Y*1000 + Z.
int _versionNumber(String version) {
  final [major, minor, patch] = version.split('.').map(int.parse).toList();
  return major * 1000000 + minor * 1000 + patch;
}
