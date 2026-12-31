import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_index.drift.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_lookup.drift.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';
import 'package:search_engine/src/tables/search_state.dart';
import 'package:search_engine/src/tables/search_state.drift.dart';

/// One SQL statement, with what has to be bound to it — for what drift's
/// query builder cannot say: FTS5 functions, window functions, and a plan
/// the query planner has to be steered into.
@internal
typedef Statement = ({String sql, List<Variable<Object>> variables});

/// SQLite builds before 3.32 accept at most 999 variables per statement; leave
/// headroom for extra filter bindings alongside an `IN (...)` list.
@internal
const int maxSqlVariables = 500;

/// Comma-separated `?` placeholders for an SQL `IN (...)` list of [count] items.
@internal
String sqlPlaceholders(int count) => List.filled(count, '?').join(', ');

/// The SQL name of [column], double-quoted.
@internal
String quoteColumn(Column<Object> column) => quoteIdentifier(column.name);

/// Tables of an older version of this package, dropped by
/// `SearchDatabaseMixin.resetSearchSchema`. `global_search` is one of them
/// now: the documents live in one FTS5 table per kind.
@internal
const List<String> legacySearchTableNames = [
  'pending_search_items',
  'search_index_cursors',
  'global_search',
];

/// Every per-kind document table in [db], of every generation.
@internal
Future<List<String>> documentTableNames(GeneratedDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        r"AND name LIKE 'global\_search\_\_%' ESCAPE '\'",
      )
      .get();
  return [
    for (final row in rows)
      if (_documentTable.hasMatch(row.read<String>('name')))
        row.read<String>('name'),
  ];
}

/// This release's `global_search__<kind>__<user>__g<n>` and the
/// `global_search__<kind>__g<n>` of the release before it, which a repair
/// drops along with everything else.
final RegExp _documentTable = RegExp(r'^global_search__[A-Za-z0-9_]+__g\d+$');

/// Prefix of every trigger the engine installs. `_` is a `LIKE` wildcard, so
/// always match it as `LIKE 'search\_engine\_\_%' ESCAPE '\'`.
@internal
const String triggerPrefix = 'search_engine__';

/// The `search_lookup` table of [db].
@internal
TableInfo<SearchLookup, SearchLookupData> lookupTableOf(GeneratedDatabase db) =>
    _find<SearchLookup, SearchLookupData>(db, 'search_lookup');

/// The `search_index` table of [db].
@internal
TableInfo<SearchIndex, SearchIndexRow> searchIndexTable(GeneratedDatabase db) =>
    _find<SearchIndex, SearchIndexRow>(db, 'search_index');

/// The `search_queue` table of [db].
@internal
TableInfo<SearchQueue, SearchQueueRow> searchQueueTable(GeneratedDatabase db) =>
    _find<SearchQueue, SearchQueueRow>(db, 'search_queue');

/// The `search_state` table of [db].
@internal
TableInfo<SearchState, SearchStateRow> searchStateTable(GeneratedDatabase db) =>
    _find<SearchState, SearchStateRow>(db, 'search_state');

/// The drift-declared tables this package owns in a host database.
@internal
List<TableInfo<Table, Object?>> searchSchemaTables(GeneratedDatabase db) => [
  lookupTableOf(db),
  searchQueueTable(db),
  searchStateTable(db),
  searchIndexTable(db),
];

/// Everything `resetSearchSchema` creates: the tables and their indexes.
@internal
List<DatabaseSchemaEntity> searchSchemaEntities(GeneratedDatabase db) => [
  ...searchSchemaTables(db),
  idxSearchLookupUserKindScope,
  idxSearchLookupDocument,
  idxSearchQueueSeq,
];

/// Drops every search table of this and of earlier versions of the package —
/// the per-kind FTS5 tables and every `search_engine__…` trigger included —
/// and creates the current schema.
///
/// What `SearchDatabaseMixin.resetSearchSchema` does inside a host's own
/// migration, and what `SearchEngine.start()` does by itself when it finds
/// tables that are not what this version declares.
@internal
Future<void> resetSearchStorage(GeneratedDatabase db, Migrator m) async {
  for (final name in (await readSearchTriggers(db)).keys) {
    await dropSearchTrigger(db, name);
  }
  for (final name in [
    ...legacySearchTableNames,
    ...await documentTableNames(db),
    for (final table in searchSchemaTables(db)) table.actualTableName,
  ]) {
    await m.deleteTable(name);
  }
  for (final entity in searchSchemaEntities(db)) {
    await m.create(entity);
  }
}

/// The `search_engine__…` triggers that exist in [db] right now, by name,
/// with the SQL text SQLite stored for them.
@internal
Future<Map<String, String>> readSearchTriggers(GeneratedDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' "
        r"AND name LIKE ? ESCAPE '\'",
        variables: [Variable.withString(r'search\_engine\_\_%')],
      )
      .get();
  return {
    for (final row in rows)
      row.read<String>('name'): row.readNullable<String>('sql') ?? '',
  };
}

/// Drops the trigger [name]; harmless when it is already gone.
@internal
Future<void> dropSearchTrigger(GeneratedDatabase db, String name) =>
    db.customStatement('DROP TRIGGER IF EXISTS ${quoteIdentifier(name)}');

/// Wraps [name] in double quotes for use as an SQL identifier.
@internal
String quoteIdentifier(String name) => '"${name.replaceAll('"', '""')}"';

TableInfo<T, D> _find<T extends Table, D>(GeneratedDatabase db, String name) =>
    db.allTables.whereType<TableInfo<T, D>>().firstWhere(
      (t) => t.actualTableName == name,
      orElse: () => throw StateError(
        'The $name table is missing from this database. Add\n'
        "  include: {'package:search_engine/src/tables/search_tables.drift'}\n"
        'to your @DriftDatabase annotation, re-run build_runner, and create '
        'the tables in a migration (resetSearchSchema(m) does it in one line).',
      ),
    );
