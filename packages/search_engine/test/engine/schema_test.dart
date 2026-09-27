import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

Future<Set<String>> _tableNames(TestDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
      .get();
  return {for (final row in rows) row.read<String>('name')};
}

/// Turns a fresh database into what version 0.2 of this package left behind:
/// the pending queue, the cursors, a `search_lookup` without `scope` or
/// `updated_at_ms`, and no queue or state at all.
Future<void> _degradeToOldSchema(TestDatabase db) async {
  for (final statement in [
    'DROP TABLE search_lookup',
    'DROP TABLE search_queue',
    'DROP TABLE search_state',
    'CREATE TABLE search_lookup (original_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, user_id TEXT NOT NULL, fts_rowid INTEGER '
        'NOT NULL, PRIMARY KEY (original_id, kind, user_id))',
    'CREATE TABLE pending_search_items (user_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, id TEXT NOT NULL, string_data TEXT NOT NULL, '
        'deleted INTEGER NOT NULL DEFAULT 0, try_count INTEGER NOT NULL '
        'DEFAULT 0, PRIMARY KEY (id, kind))',
    'CREATE TABLE search_index_cursors (user_id TEXT NOT NULL, '
        'kind TEXT NOT NULL, last_indexed_at_ms INTEGER NOT NULL, '
        'last_indexed_id TEXT NOT NULL, PRIMARY KEY (user_id, kind))',
    'CREATE TRIGGER "search_engine__project_notes__ai" AFTER INSERT ON '
        '"project_notes" BEGIN SELECT 1; END',
  ]) {
    await db.customStatement(statement);
  }
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  test('resetSearchSchema leaves a database with the old tables ready to '
      'index', () async {
    await _degradeToOldSchema(db);
    await putNote(db, id: 'n1', title: 'written under the old schema');

    await db.upgradeSearchSchema();

    final tables = await _tableNames(db);
    expect(
      tables,
      containsAll(['search_lookup', 'search_queue', 'search_state']),
    );
    expect(tables, isNot(contains('pending_search_items')));
    expect(tables, isNot(contains('search_index_cursors')));
    expect(
      (await triggersOf(db)).map((t) => t.name),
      isEmpty,
      reason: 'the triggers of the old schema go with it',
    );

    final search = engineFor(db);
    await search.start(userId: 'u1');
    await search.indexNow();

    expect(await hits(search, 'old schema'), equals(['n1']));
    final document = await db.select(db.searchLookup).getSingle();
    expect(document.scope, isNull, reason: 'the new columns are there');
  });

  test('resetSearchSchema throws away the documents and the engine builds '
      'them again', () async {
    final search = engineFor(db);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'indexed before the migration');
    await search.indexNow();
    expect(await hits(search, 'before the migration'), equals(['n1']));

    await db.upgradeSearchSchema();
    expect(await db.select(db.searchLookup).get(), isEmpty);

    final afterwards = engineFor(db);
    await afterwards.start(userId: 'u1');
    await afterwards.indexNow();

    expect(await hits(afterwards, 'before the migration'), equals(['n1']));
  });
}
