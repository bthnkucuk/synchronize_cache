// The package's own four tables are derived data, so a release that changes
// their layout repairs them itself: an app that upgrades a dependency must
// not have to remember a migration, and the alternative symptom is SQLite
// rejecting every document write.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

/// Counts the statements that create or drop a regular table or an index —
/// the fingerprint of a repair. The per-kind FTS5 tables are `CREATE VIRTUAL
/// TABLE`, and the triggers are their own statement, so neither is counted.
class _Schema extends QueryInterceptor {
  final List<String> statements = [];

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final sql = statement.toUpperCase();
    if (sql.contains('DROP TABLE') ||
        sql.contains('DROP INDEX') ||
        sql.contains('CREATE INDEX') ||
        (sql.contains('CREATE TABLE') && !sql.contains('VIRTUAL'))) {
      statements.add(statement);
    }
    return super.runCustom(executor, statement, args);
  }
}

/// The `search_lookup` of the release before this one: keyed by the
/// document, with the rowid of the FTS5 row in a column of its own — so the
/// key and the columns are what can be noticed about it.
Future<void> degradeToPreviousLookup(TestDatabase db) async {
  for (final statement in [
    'DROP TABLE search_lookup',
    'CREATE TABLE search_lookup ('
        '"original_id" TEXT NOT NULL, '
        '"kind" TEXT NOT NULL, '
        '"user_id" TEXT NOT NULL, '
        '"fts_rowid" INTEGER NOT NULL, '
        '"generation" INTEGER NOT NULL DEFAULT 0, '
        '"scope" TEXT NULL, '
        '"updated_at_ms" INTEGER NULL, '
        'PRIMARY KEY ("original_id", "kind", "user_id", "generation"))',
    'CREATE INDEX IF NOT EXISTS idx_search_lookup_user_kind_scope '
        'ON search_lookup (user_id, kind, scope)',
    'CREATE INDEX IF NOT EXISTS idx_search_lookup_kind_rowid '
        'ON search_lookup (kind, generation, fts_rowid)',
  ]) {
    await db.customStatement(statement);
  }
}

/// The `search_index` of the release before this one, keyed by kind alone,
/// with the one FTS5 table per kind it described.
Future<void> degradeToPreviousIndex(TestDatabase db) async {
  for (final statement in [
    'DROP TABLE search_index',
    'CREATE TABLE search_index ('
        '"kind" TEXT NOT NULL, '
        '"live_generation" INTEGER NOT NULL, '
        '"building_generation" INTEGER NULL, '
        '"storage_version" INTEGER NOT NULL, '
        'PRIMARY KEY ("kind"))',
    "INSERT INTO search_index VALUES ('notes', 0, NULL, 2)",
  ]) {
    await db.customStatement(statement);
  }
  await FtsTables(db).create('global_search__notes__g0');
}

/// The columns of [table] that SQLite has in its primary key.
Future<Set<String>> keyOf(TestDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA table_info($table)').get();
  return {
    for (final row in rows)
      if (row.read<int>('pk') > 0) row.read<String>('name'),
  };
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  test('a lookup table of the previous release is rebuilt, and documents are '
      'written again', () async {
    await degradeToPreviousLookup(db);
    await putNote(db, id: 'n1', title: 'a note about foxes');
    final search = engineFor(db, tables: [db.notes]);
    final events = recordEvents(search);

    await search.start(userId: 'u1');
    await search.indexNow();

    expect(await hits(search, 'foxes'), equals(['n1']));
    expect(
      await keyOf(db, 'search_lookup'),
      equals({'id'}),
      reason: 'the table is the one this version declares',
    );
    expect(
      events.whereType<RebuildStarted>().single.reason,
      equals(RebuildReason.storageVersion),
      reason: 'the app hears why everything is being indexed again',
    );
  });

  test('the repair can be read off the engine after start returns', () async {
    await degradeToPreviousLookup(db);
    final clock = TestClock();
    final search = engineFor(db, tables: [db.notes], clock: clock);

    // Nobody listened to events: this app awaits start() before its first
    // frame, which is exactly when the repair is decided.
    await search.start(userId: 'u1');

    expect(search.lastRebuild?.reason, equals(RebuildReason.storageVersion));
    expect(search.lastRebuild?.kinds, equals({'notes'}));
    expect(search.lastRebuild?.at, equals(clock.now()));
  });

  test('a table that is missing entirely is created', () async {
    await db.customStatement('DROP TABLE search_state');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    final search = engineFor(db, tables: [db.notes]);

    await search.start(userId: 'u1');
    await search.indexNow();

    expect(await hits(search, 'foxes'), equals(['n1']));
    expect(await db.select(db.searchState).get(), hasLength(1));
  });

  test('the rows of the app are untouched by a repair', () async {
    await degradeToPreviousLookup(db);
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await putNote(db, id: 'n2', title: 'another note about foxes');
    await putNode(db, id: 'p1', noteId: 'n1', body: 'a paragraph');
    final search = engineFor(db, tables: [db.notes]);

    await search.start(userId: 'u1');

    expect(
      (await db.select(db.notes).get()).map((note) => note.id),
      unorderedEquals(['n1', 'n2']),
    );
    expect(await db.select(db.noteNodes).get(), hasLength(1));
  });

  test('a healthy database is not touched', () async {
    final schema = _Schema();
    final watched = TestDatabase(NativeDatabase.memory().interceptWith(schema));
    addTearDown(watched.close);
    final first = engineFor(watched, tables: [watched.notes]);
    await first.start(userId: 'u1');
    await putNote(watched, id: 'n1', title: 'a note about foxes');
    await first.indexNow();
    first.dispose();
    schema.statements.clear();

    final second = engineFor(watched, tables: [watched.notes]);
    await second.start(userId: 'u1');
    await second.indexNow();

    expect(
      schema.statements,
      isEmpty,
      reason: 'nothing is dropped and nothing is created again',
    );
    expect(await hits(second, 'foxes'), equals(['n1']));
  });

  test('an index table of the previous release — one table per kind, keyed '
      'by kind — is rebuilt as one per kind and user', () async {
    await degradeToPreviousIndex(db);
    await putNote(db, id: 'n1', title: 'a note about foxes');
    final search = engineFor(db, tables: [db.notes]);

    await search.start(userId: 'u1');
    await search.indexNow();

    expect(await keyOf(db, 'search_index'), equals({'kind', 'user_id'}));
    expect(
      await documentTables(db),
      equals(['global_search__notes__u7531__g0']),
      reason: 'the old table went with the repair',
    );
    expect(search.lastRebuild?.reason, equals(RebuildReason.storageVersion));
    expect(await hits(search, 'foxes'), equals(['n1']));
  });

  test('a pre-subscribed watchIndexState() survives a search_index repair on '
      'start', () async {
    await degradeToPreviousIndex(db);
    await putNote(db, id: 'n1', title: 'upgrade note');

    final search = engineFor(db, tables: [db.notes]);
    final errors = <Object>[];
    final states = <IndexState>[];
    final sub = search.watchIndexState().listen(
      states.add,
      onError: errors.add,
    );
    addTearDown(sub.cancel);

    await search.start(userId: 'u1');
    await search.indexNow();
    await pumpEventQueue();

    expect(errors, isEmpty);
    expect(states.last.documents, equals(1));
  });
}
