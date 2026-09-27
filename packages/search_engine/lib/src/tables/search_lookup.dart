import 'package:drift/drift.dart';

/// Maps a `(user_id, kind, original_id)` triple to the rowid of the document
/// in its kind's FTS5 table, so a document can be replaced or removed
/// without searching the index for it.
///
/// [scope] and [updatedAtMs] live here rather than in the FTS5 tables: those
/// cannot be indexed on anything but their text, this one can. "Search inside
/// this project" and "newest first" therefore stay index lookups instead of
/// scans over every hit.
///
/// One regular table for every kind, on purpose: it is what drift's streams
/// watch, and one subscription is cheaper than one per kind.
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_search_lookup_user_kind_scope '
  'ON search_lookup (user_id, kind, scope)',
)
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_search_lookup_kind_rowid '
  'ON search_lookup (kind, generation, fts_rowid)',
)
class SearchLookup extends Table {
  /// Id of the row the document was built from.
  TextColumn get originalId => text()();

  /// The registered kind the row belongs to, which is also the FTS5 table it
  /// is indexed in.
  TextColumn get kind => text()();

  /// Owner of the row, `''` for the documents of a table without a user
  /// column — those belong to everybody who uses the database.
  TextColumn get userId => text()();

  /// The rowid inside the FTS5 table of [generation].
  IntColumn get ftsRowid => integer()();

  /// Which generation of the kind's table [ftsRowid] points into.
  ///
  /// Part of the key, which is what lets a rebuild fill its new generation
  /// while the live one keeps answering: a document written into generation
  /// n+1 is a row beside the live one, not a replacement of it. The swap
  /// drops every row that is not of the generation it makes live, in the
  /// transaction that makes it live.
  IntColumn get generation => integer().withDefault(const Constant(0))();

  /// Value the app declared as `SearchText.scope` (a project id, a folder),
  /// `null` when the kind has no scope column.
  TextColumn get scope => text().nullable()();

  /// `updated_at` of the indexed row (ms since epoch, UTC), `null` when the
  /// table has no such column.
  IntColumn get updatedAtMs => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {originalId, kind, userId, generation};

  @override
  String get tableName => 'search_lookup';
}
