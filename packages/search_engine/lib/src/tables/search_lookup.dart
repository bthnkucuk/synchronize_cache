import 'package:drift/drift.dart';

/// One row per document: where it came from, and — as this table's own
/// [id] — the rowid it has in its kind's FTS5 table.
///
/// The document tables hold the text and nothing else. Everything a hit
/// carries back, and everything a search filters or sorts on besides the
/// text, is here: an FTS5 table cannot be indexed on anything but its
/// tokens, this one can, so "search inside this project" and "newest first"
/// stay index lookups instead of scans over every hit. And the page of a
/// search finds its rows by rowid, which is this table's key.
///
/// One regular table for every kind, on purpose: it is what drift's streams
/// watch, and one subscription is cheaper than one per kind.
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_search_lookup_user_kind_scope '
  'ON search_lookup (user_id, kind, scope)',
)
@TableIndex.sql(
  'CREATE UNIQUE INDEX IF NOT EXISTS idx_search_lookup_document '
  'ON search_lookup (kind, user_id, generation, original_id)',
)
class SearchLookup extends Table {
  /// The document's rowid in its FTS5 table — an alias of this table's own
  /// rowid, so SQLite hands it out and it is unique across every document
  /// table at once.
  ///
  /// A batch of documents is written in the order of this column, which is
  /// what keeps FTS5 from writing out a segment in the middle of it.
  IntColumn get id => integer()();

  /// Id of the row the document was built from.
  TextColumn get originalId => text()();

  /// The registered kind the row belongs to, which is also the FTS5 table it
  /// is indexed in.
  TextColumn get kind => text()();

  /// Owner of the row, `''` for the documents of a table without a user
  /// column — those belong to everybody who uses the database.
  TextColumn get userId => text()();

  /// Which generation of the kind's table the document is in.
  ///
  /// Part of the document's key, which is what lets a rebuild fill its new
  /// generation while the live one keeps answering: a document written into
  /// generation n+1 is a row beside the live one, not a replacement of it.
  /// The swap drops every row that is not of the generation it makes live,
  /// in the transaction that makes it live.
  IntColumn get generation => integer().withDefault(const Constant(0))();

  /// Value the app declared as `SearchText.scope` (a project id, a folder),
  /// `null` when the kind has no scope column.
  TextColumn get scope => text().nullable()();

  /// `updated_at` of the indexed row (ms since epoch, UTC), `null` when the
  /// table has no such column.
  IntColumn get updatedAtMs => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  String get tableName => 'search_lookup';
}
