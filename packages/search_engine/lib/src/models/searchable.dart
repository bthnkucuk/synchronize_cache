import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

/// The columns the engine looks for by name, unless a table says otherwise.
///
/// Only [id] has to exist; the others are used when the table happens to have
/// them. `SyncColumns` from `offline_first_sync_drift` provides [deletedAt],
/// [deletedAtLocal] and [updatedAt] under exactly these names, which is why a
/// synchronized table needs no extra configuration here.
abstract final class SearchColumns {
  /// Stable id of a row — becomes the `original_id` of its document.
  static const String id = 'id';

  /// Owner of a row. A table that has it is indexed per user; a table that
  /// does not is indexed once and searchable by everyone.
  static const String userId = 'user_id';

  /// Server-side soft delete.
  static const String deletedAt = 'deleted_at';

  /// Local soft delete, before the server has confirmed it.
  static const String deletedAtLocal = 'deleted_at_local';

  /// Last change of a row; stored with its document.
  static const String updatedAt = 'updated_at';

  /// A row is treated as deleted while any of these columns is not null.
  static const List<String> deleted = [deletedAt, deletedAtLocal];
}

/// Which columns of a table hold the text a user searches for.
///
/// The columns are the ones declared in the table class, so the engine reads
/// their real SQL names and never has to be told them twice:
///
/// ```dart
/// @override
/// SearchText get searchText =>
///     SearchText(title: title, description: description, scope: projectId);
/// ```
///
/// All three are optional — a kind whose rows only have a title declares only
/// [title]. [scope] is not indexed as text: it is stored next to the document
/// so a search can later be narrowed to one project, folder or notebook.
@immutable
final class const SearchText({
  /// Column shown as the headline of a hit and weighted highest.
  final Column<String>? title,

  /// Column shown under the title of a hit.
  final Column<String>? description,

  /// Column that says where the row belongs, for example a project id.
  final Column<String>? scope,
});

/// What the engine needs to know about a table to index it: the [Searchable]
/// mixin on a table class and [SearchableTable] both implement it, and both
/// are accepted in `SearchEngine(tables: [...])`.
///
/// Do not implement this directly — mix [Searchable] into the table class, or
/// wrap the table in `SearchableTable.of(...)`.
abstract interface class SearchSource {
  /// Stable name of this kind in the index, in `SearchQuery(kinds: ...)` and
  /// in events. Defaults to the SQL table name and may differ from it.
  String get searchKind;

  /// The columns to index. See [SearchText].
  SearchText get searchText;

  /// Name of the id column. Defaults to [SearchColumns.id].
  String get searchIdColumn;

  /// Name of the column that scopes rows to a user, or `null` for a table
  /// whose rows belong to everybody. Defaults to [SearchColumns.userId] and
  /// is ignored when the table has no such column.
  String? get searchUserColumn;

  /// Columns that mark a row as deleted while they are not null. Defaults to
  /// [SearchColumns.deleted]; the ones the table does not have are ignored.
  List<String> get searchDeletedColumns;

  /// Name of the column holding the last change of a row, stored with its
  /// document. Defaults to [SearchColumns.updatedAt] and is ignored when the
  /// table has no such column.
  String? get searchUpdatedAtColumn;
}

/// Makes a drift table searchable, the way `SyncColumns` makes one
/// synchronizable: everything the index needs is declared next to the columns
/// it is about.
///
/// ```dart
/// class ProjectNotes extends Table with SyncColumns, Searchable {
///   TextColumn get id => text()();
///   TextColumn get userId => text()();
///   TextColumn get projectId => text().nullable()();
///   TextColumn get title => text().nullable()();
///   TextColumn get description => text().nullable()();
///
///   @override
///   Set<Column> get primaryKey => {userId, id};
///
///   @override
///   String get searchKind => 'notes';
///
///   @override
///   SearchText get searchText =>
///       SearchText(title: title, description: description, scope: projectId);
/// }
/// ```
///
/// Register the generated table — `SearchEngine(tables: [db.projectNotes])`.
/// Text that is not in a column of the row (child rows, a file on a CDN) is
/// added with `SearchableTable.of(db.projectNotes, content: ...)`.
mixin Searchable on Table implements SearchSource {
  /// The SQL name of this table. Override it with a fixed string to keep the
  /// index stable when the table is renamed, or when the app's kind names
  /// differ from its table names (`notes` for `project_notes`).
  @override
  String get searchKind => switch (this) {
    final TableInfo<Table, Object?> table => table.actualTableName,
    // Only reachable when the table class itself is passed to the engine
    // instead of the generated table that drift builds from it.
    _ => throw StateError(
      'searchKind was read on the table definition $runtimeType instead of '
      'the table drift generated from it. Register db.<table> with '
      'SearchEngine, or override searchKind with a fixed name.',
    ),
  };

  @override
  String get searchIdColumn => SearchColumns.id;

  @override
  String? get searchUserColumn => SearchColumns.userId;

  @override
  List<String> get searchDeletedColumns => SearchColumns.deleted;

  @override
  String? get searchUpdatedAtColumn => SearchColumns.updatedAt;
}
