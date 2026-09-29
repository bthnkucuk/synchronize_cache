import 'package:docs_example/database/database.dart';

/// What [resetScratchDatabase] did: the search engine's index tables it
/// dropped, and the tables it emptied.
typedef ScratchReset = ({int indexTables, int tables});

/// The tables the search engine keeps next to its documents — part of the
/// app's schema, so they are emptied, never dropped.
const _searchEngineTables = [
  'search_queue',
  'search_lookup',
  'search_index',
  'search_state',
];

/// Empties a scenario list's scratch database [db] of everything a run can
/// leave behind: every row of every table of the app's schema, and every
/// table the search engine made at run time — one FTS5 table per kind, user
/// and generation (`global_search__notes__u…__g0`), with the shadow tables
/// FTS5 keeps beside it, of every user a run ever made up here.
///
/// The index tables are *dropped* rather than asked to forget: a table
/// that was damaged — QA round 3's N1 left every scenario user's notes
/// index without its data blocks — refuses the commands that would empty
/// it, while `DROP TABLE` needs nothing of its data. The schema stays; the
/// next run starts from nothing, and its engine creates what it needs.
Future<ScratchReset> resetScratchDatabase(AppDatabase db) async {
  final indexTables = await dropSearchIndexTables(db);
  var tables = 0;
  await db.transaction(() async {
    // Children before parents would do as well; deferring the checks to the
    // commit lets the loop go in any order.
    await db.customStatement('PRAGMA defer_foreign_keys = ON');
    for (final table in db.allTables) {
      await db.customStatement('DELETE FROM "${table.actualTableName}"');
      tables++;
    }
    // A delete above fires the engine's triggers, which queue the row again.
    for (final table in _searchEngineTables) {
      await db.customStatement('DELETE FROM "$table"');
    }
  });
  return (indexTables: indexTables, tables: tables);
}

/// Drops every document table of the search engine in [db] — every kind,
/// every user, every generation — with the shadow tables of each, and
/// empties the engine's own bookkeeping: what it remembers of those tables,
/// its queue, its lookups. Returns how many document tables went.
///
/// What a wipe of a database with index tables has to do: emptying the
/// app's tables leaves the engine's documents and its memory of them, and
/// the next `start()` of any user opens every table it remembers — a
/// damaged one included. Without either, the engine's next `start()` finds
/// no table and no memory of one, and fills the index from the rows that
/// are there.
Future<int> dropSearchIndexTables(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        r"AND name LIKE 'global\_search\_\_%' ESCAPE '\' "
        "AND sql LIKE 'CREATE VIRTUAL TABLE%'",
      )
      .get();
  for (final row in rows) {
    await db.customStatement(
      'DROP TABLE IF EXISTS "${row.read<String>('name')}"',
    );
  }
  for (final table in _searchEngineTables) {
    await db.customStatement('DELETE FROM "$table"');
  }
  return rows.length;
}
