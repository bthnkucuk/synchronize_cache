import 'package:drift/drift.dart';

/// Which FTS5 table answers for a kind, and which one is being built.
///
/// Every kind has its own index table, so a search of one kind never walks
/// another kind's postings. The tables are runtime objects like the triggers
/// — created, dropped and swapped by the engine — and this is where it
/// remembers what it created.
@DataClassName('SearchIndexRow')
class SearchIndex extends Table {
  /// The registered kind.
  TextColumn get kind => text()();

  /// The generation queries read: `global_search__<kind>__g<n>`.
  IntColumn get liveGeneration => integer()();

  /// The generation a rebuild is filling, `null` when none is running. A
  /// rebuild that was interrupted leaves this set; the next `start()` throws
  /// that table away and begins again, while the live one keeps answering.
  IntColumn get buildingGeneration => integer().nullable()();

  /// The layout and tokenizer this package wrote the table with. When a new
  /// version of the package changes them, the kind is rebuilt silently.
  IntColumn get storageVersion => integer()();

  @override
  Set<Column<Object>> get primaryKey => {kind};

  @override
  String get tableName => 'search_index';
}
