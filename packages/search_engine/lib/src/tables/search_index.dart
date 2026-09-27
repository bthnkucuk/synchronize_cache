import 'package:drift/drift.dart';

/// Which FTS5 table answers for a kind and a user, and which one is being
/// built.
///
/// Every kind has one index table per user — and one, under the user `''`,
/// for the documents of tables without a user column, which everybody can
/// search. A search then reads the postings of one user and one kind and
/// nothing else: no filter on an owner column, which FTS5 could only apply
/// by loading the text of every matching document. The tables are runtime
/// objects like the triggers — created when the first document of a user
/// and kind is written, dropped and swapped by the engine — and this is
/// where it remembers what it created.
@DataClassName('SearchIndexRow')
class SearchIndex extends Table {
  /// The registered kind.
  TextColumn get kind => text()();

  /// The user whose documents the table holds; `''` for the shared ones.
  TextColumn get userId => text()();

  /// The generation queries read: `global_search__<kind>__<user>__g<n>`.
  IntColumn get liveGeneration => integer()();

  /// The generation a rebuild is filling, `null` when none is running. A
  /// rebuild that was interrupted leaves this set; the next `start()` throws
  /// that table away and begins again, while the live one keeps answering.
  IntColumn get buildingGeneration => integer().nullable()();

  /// The layout and tokenizer this package wrote the table with. When a new
  /// version of the package changes them, the kind is rebuilt silently.
  IntColumn get storageVersion => integer()();

  @override
  Set<Column<Object>> get primaryKey => {kind, userId};

  @override
  String get tableName => 'search_index';
}
