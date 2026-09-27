import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';

import 'test_database.drift.dart';

/// The three columns `SyncColumns` adds to a synchronized table, declared
/// here because `search_engine` must not depend on the sync package: the
/// engine finds them by name, exactly as it would find the real ones.
mixin TestSyncColumns on Table {
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  DateTimeColumn get deletedAtLocal => dateTime().nullable()();
}

/// The awkward case, on purpose: the kind (`notes`) is not the table name
/// (`project_notes`), the primary key is `{user_id, id}`, rows are soft
/// deleted, and the text lives in three different columns.
class Notes extends Table with TestSyncColumns, Searchable {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get projectId => text().nullable()();
  TextColumn get title => text().nullable()();
  TextColumn get description => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {userId, id};

  @override
  String get tableName => 'project_notes';

  @override
  String get searchKind => 'notes';

  @override
  SearchText get searchText =>
      SearchText(title: title, description: description, scope: projectId);
}

/// The paragraphs of a note: the text a user searches for is here, not in
/// the note itself, which is why `notes` needs a `content` callback and a
/// dependency on this table.
///
/// The column is `body` rather than `text` because `text` is drift's own
/// column builder inside a table class.
class NoteNodes extends Table {
  TextColumn get id => text()();
  TextColumn get noteId => text()();
  TextColumn get userId => text()();
  TextColumn get body => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Normally `null`. The registration test points it at a column of another
/// table — the mistake the engine has to catch while it is being built.
Column<String>? borrowedTagTitle;

/// A plain single-key table with no user column at all: its documents are
/// shared by everybody who uses the database.
class Tags extends Table with Searchable {
  TextColumn get id => text()();
  TextColumn get label => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  SearchText get searchText => SearchText(title: borrowedTagTitle ?? label);
}

/// Searchable, but without the `id` column the engine expects.
class Boards extends Table with Searchable {
  TextColumn get boardId => text()();
  TextColumn get name => text()();

  @override
  Set<Column<Object>> get primaryKey => {boardId};

  @override
  SearchText get searchText => SearchText(title: name);
}

/// Knows nothing about searching — registered with `SearchableTable.of` and
/// row callbacks.
class Articles extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get headline => text()();
  TextColumn get body => text().nullable()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// A host database, built the way the README tells apps to build one: one
/// `include:`, `with SearchDatabaseMixin`, and its own tables.
@DriftDatabase(
  include: {'package:search_engine/src/tables/search_tables.drift'},
  tables: [Notes, Tags, Articles, Boards, NoteNodes],
)
class TestDatabase extends $TestDatabase with SearchDatabaseMixin {
  /// [executor] is for the tests that count what reaches SQLite.
  TestDatabase([QueryExecutor? executor])
    : super(executor ?? NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  /// What a host app writes in `onUpgrade`; a test cannot reach
  /// `createMigrator()` from outside the class.
  Future<void> upgradeSearchSchema() => resetSearchSchema(createMigrator());
}

/// The same schema without `SearchDatabaseMixin` — what the engine has to
/// refuse.
@DriftDatabase(
  include: {'package:search_engine/src/tables/search_tables.drift'},
  tables: [Notes],
)
class UnmixedDatabase extends $UnmixedDatabase {
  UnmixedDatabase() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;
}
