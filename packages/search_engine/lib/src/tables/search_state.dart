import 'package:drift/drift.dart';

/// What the engine has already indexed for a `(user, kind)` pair — the
/// search-side counterpart of `sync_cursors`.
///
/// A missing row means "this user's rows of this kind were never indexed", so
/// the next `start()` queues all of them. A row whose [indexVersion] differs
/// from `SearchConfig.indexVersion` means the app changed what it puts into
/// the index (a new field, a different normalizer), so its documents are
/// dropped and rebuilt.
///
/// [userId] is `''` for kinds whose table has no user column: their documents
/// are shared, and backfilling them once is enough for every user.
@DataClassName('SearchStateRow')
class SearchState extends Table {
  /// Owner of the indexed rows, `''` when the table has no user column.
  TextColumn get userId => text()();

  /// Registered kind.
  TextColumn get kind => text()();

  /// `SearchConfig.indexVersion` the documents were built with.
  IntColumn get indexVersion => integer()();

  /// When the last backfill of this pair finished (ms since epoch, UTC).
  IntColumn get backfilledAtMs => integer()();

  @override
  Set<Column<Object>> get primaryKey => {userId, kind};

  @override
  String get tableName => 'search_state';
}
