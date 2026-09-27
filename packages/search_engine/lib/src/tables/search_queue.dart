import 'package:drift/drift.dart';

/// Durable queue of rows waiting to be (re-)indexed.
///
/// SQLite triggers installed by `SearchEngine.start()` write into this table,
/// so every change reaches it: local writes, rows a sync pulled in, conflict
/// resolution, raw SQL, and writes made by another isolate or connection.
/// A queue row is removed in the same transaction that writes its document,
/// which is why an app that is killed mid-indexing loses nothing.
///
/// One row per `(kind, entityId, userId)`: a row that changes ten times
/// before the engine gets to it is indexed once, with its latest content.
/// [userId] is `''` for rows of tables without a user column — those
/// documents are shared by every user of the database.
@DataClassName('SearchQueueRow')
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_search_queue_seq ON search_queue (seq)',
)
class SearchQueue extends Table {
  /// Registered kind of the table the row belongs to.
  TextColumn get kind => text()();

  /// Value of the table's id column — the `original_id` of the document.
  TextColumn get entityId => text()();

  /// Owner of the row, `''` when the table has no user column.
  TextColumn get userId => text()();

  /// Strictly increases while a queue row lives: re-enqueueing a row that is
  /// already queued always raises its `seq` above every other queued row.
  ///
  /// The drain deletes a row it has indexed by the `seq` it read, so a row
  /// that changed while it was being indexed stays queued instead of being
  /// dropped with a stale document written for it.
  IntColumn get seq => integer()();

  /// When the row was last put into the queue (ms since epoch, UTC).
  IntColumn get enqueuedAtMs => integer()();

  /// Failed attempts since the row last changed. At
  /// `SearchConfig.maxTryCount` the document is stuck and no longer retried;
  /// a new change to the row resets the counter.
  IntColumn get tryCount => integer().withDefault(const Constant(0))();

  /// Message of the last failure, kept for the stuck-document API.
  TextColumn get lastError => text().nullable()();

  /// When the last attempt was made (ms since epoch, UTC).
  IntColumn get lastTriedAtMs => integer().nullable()();

  /// Earliest time the next attempt may run (ms since epoch, UTC); `null`
  /// means "due now". Set by the exponential backoff after a failure.
  IntColumn get nextAttemptAtMs => integer().nullable()();

  /// Whether the document still needs its `content` callback to run. Set by
  /// the trigger, cleared by the content pass.
  BoolColumn get contentPending =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {kind, entityId, userId};

  @override
  String get tableName => 'search_queue';
}
