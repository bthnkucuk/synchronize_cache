import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/queue_filters.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// The durable side of indexing: what is queued, what failed, and how far
/// each `(user, kind)` has been backfilled.
///
/// Triggers write into `search_queue` behind drift's back, which is why
/// nothing here assumes it is the only writer: rows are taken with the `seq`
/// they had when they were read, and acknowledged only while that `seq` is
/// still the current one.
@internal
final class SearchQueueService {
  SearchQueueService(this._db) : _queue = searchQueueTable(_db);

  final GeneratedDatabase _db;
  final TableInfo<SearchQueue, SearchQueueRow> _queue;

  SearchQueue get _q => _queue.asDslTable;

  /// The next rows to index for [userId], oldest first.
  ///
  /// [afterSeq] is the drain's cursor within one run: a row that failed keeps
  /// its `seq` and is therefore left alone until the next run, while a row
  /// that changed while the run was going gets a higher one and is picked up
  /// again.
  Future<List<SearchQueueRow>> takeDue({
    required String userId,
    required Set<String> kinds,
    required int afterSeq,
    required DateTime now,
    required int maxTryCount,
    required int limit,
  }) {
    if (kinds.isEmpty) return Future.value(const <SearchQueueRow>[]);
    final nowMs = now.toUtc().millisecondsSinceEpoch;
    final query = _db.select(_queue)
      ..where(
        (t) =>
            ownedBy(t, userId) &
            t.kind.isIn(kinds) &
            t.seq.isBiggerThanValue(afterSeq) &
            t.tryCount.isSmallerThanValue(maxTryCount) &
            (t.nextAttemptAtMs.isNull() |
                t.nextAttemptAtMs.isSmallerOrEqualValue(nowMs)),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.seq)])
      ..limit(limit);
    return query.get();
  }

  /// How many rows [takeDue] would still take — what a pass reports as the
  /// total it is working through.
  Future<int> countDue({
    required String userId,
    required Set<String> kinds,
    required int afterSeq,
    required DateTime now,
    required int maxTryCount,
  }) async {
    if (kinds.isEmpty) return 0;
    final nowMs = now.toUtc().millisecondsSinceEpoch;
    final count = _q.entityId.count();
    final query = _db.selectOnly(_queue)
      ..addColumns([count])
      ..where(
        ownedBy(_q, userId) &
            _q.kind.isIn(kinds) &
            _q.seq.isBiggerThanValue(afterSeq) &
            _q.tryCount.isSmallerThanValue(maxTryCount) &
            (_q.nextAttemptAtMs.isNull() |
                _q.nextAttemptAtMs.isSmallerOrEqualValue(nowMs)),
      );
    return (await query.getSingle()).read(count) ?? 0;
  }

  /// Rows of [kind] that nobody has tried to write yet: what a rebuild is
  /// still waiting for.
  ///
  /// A row that only owes its content already has its text in the new table.
  /// A row that was tried and failed does not hold the swap up either — it
  /// would hold it up for ever, since a URL that is down or a row that cannot
  /// be read fails again on every retry, and the price would be the whole
  /// kind answering from the old generation until it stopped failing. It
  /// stays queued and is written into the new live generation when its retry
  /// finally works; a stuck one stays stuck.
  ///
  /// `lastTriedAtMs` is the attempt, not `tryCount`: a content that fails for
  /// reasons of the environment is retried for free, and would otherwise
  /// never count as tried.
  Future<int> countUnattempted({
    required String userId,
    required String kind,
  }) async {
    final count = _q.entityId.count();
    final query = _db.selectOnly(_queue)
      ..addColumns([count])
      ..where(
        ownedBy(_q, userId) &
            _q.kind.equals(kind) &
            _q.contentPending.equals(false) &
            _q.lastTriedAtMs.isNull(),
      );
    return (await query.getSingle()).read(count) ?? 0;
  }

  /// Removes every queued row of [userId] — a sign-out that wipes the
  /// account. Rows of other users, and the shared `''` ones, stay.
  Future<void> forgetUser(String userId) async {
    await (_db.delete(_queue)..where((t) => t.userId.equals(userId))).go();
  }

  /// Removes what is queued for one `(user, kind)` pair.
  Future<void> forgetKind({
    required String userId,
    required String kind,
  }) async {
    await (_db.delete(
      _queue,
    )..where((t) => t.userId.equals(userId) & t.kind.equals(kind))).go();
  }

  /// Removes [row] from the queue, but only while it is still the version
  /// that was indexed. Returns whether it was: `false` means the row changed
  /// again in the meantime and stays queued.
  Future<bool> ack(SearchQueueRow row) async {
    final deleted = await (_db.delete(
      _queue,
    )..where((t) => sameRow(t, row))).go();
    return deleted > 0;
  }

  /// Notes that the document of [row] is written but its `content` callback
  /// still has to run. Guarded by the `seq`, like every other write: a row
  /// that changed in the meantime is already queued afresh, with its content
  /// flag cleared.
  Future<void> markContentPending(SearchQueueRow row) async {
    await (_db.update(_queue)..where((t) => sameRow(t, row))).write(
      const SearchQueueCompanion(contentPending: Value(true)),
    );
  }

  /// Puts off the documents whose content failed for a reason they are not to
  /// blame for — no connection, a server that is down.
  ///
  /// No attempt is spent, so an afternoon offline does not fill the index
  /// with stuck documents; the wait grows with the time the document has been
  /// waiting. Once it has been failing for [SearchConfig.contentGiveUpAfter]
  /// it is parked like a stuck one — a URL that has answered nothing for a
  /// week will not answer tomorrow.
  Future<void> postponeAll(
    List<({SearchQueueRow row, Object error, bool givenUp})> failures, {
    required DateTime now,
    required SearchConfig config,
  }) async {
    if (failures.isEmpty) return;
    final nowMs = now.toUtc().millisecondsSinceEpoch;
    await _db.batch((batch) {
      for (final failure in failures) {
        final row = failure.row;
        final pending = Duration(milliseconds: nowMs - row.enqueuedAtMs);
        batch.update(
          _queue,
          SearchQueueCompanion(
            tryCount: failure.givenUp
                ? Value(config.maxTryCount)
                : const Value.absent(),
            lastError: Value(_shorten('${failure.error}')),
            lastTriedAtMs: Value(nowMs),
            nextAttemptAtMs: Value(
              nowMs + config.backoffWhilePending(pending).inMilliseconds,
            ),
          ),
          where: (t) => sameRow(t, row),
        );
      }
    });
  }

  /// Records a failed attempt on each row and schedules the next one — in one
  /// statement batch, because a table that cannot be read fails a whole pass
  /// at a time.
  ///
  /// A row that changed in the meantime is left alone: its new version is due
  /// now and must not inherit the failure, which is what the `seq` in the
  /// condition takes care of.
  Future<void> failAll(
    List<({SearchQueueRow row, Object error})> failures, {
    required DateTime now,
    required SearchConfig config,
  }) async {
    if (failures.isEmpty) return;
    final nowMs = now.toUtc().millisecondsSinceEpoch;
    await _db.batch((batch) {
      for (final failure in failures) {
        final row = failure.row;
        batch.update(
          _queue,
          SearchQueueCompanion(
            tryCount: Value(row.tryCount + 1),
            lastError: Value(_shorten('${failure.error}')),
            lastTriedAtMs: Value(nowMs),
            nextAttemptAtMs: Value(
              nowMs + config.backoffFor(row.tryCount + 1).inMilliseconds,
            ),
          ),
          where: (t) => sameRow(t, row),
        );
      }
    });
  }

  /// When the earliest postponed document of [userId] is due again, or
  /// `null` when nothing is waiting.
  Future<DateTime?> nextAttemptAt({
    required String userId,
    required Set<String> kinds,
    required int maxTryCount,
  }) async {
    if (kinds.isEmpty) return null;
    final earliest = _q.nextAttemptAtMs.min();
    final query = _db.selectOnly(_queue)
      ..addColumns([earliest])
      ..where(
        ownedBy(_q, userId) &
            _q.kind.isIn(kinds) &
            _q.tryCount.isSmallerThanValue(maxTryCount) &
            _q.nextAttemptAtMs.isNotNull(),
      );
    final ms = (await query.getSingle()).read(earliest);
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// Queues every row of [binding] that belongs to [userId] — the backfill
  /// of a kind that was never indexed, or was indexed by another
  /// `indexVersion`.
  ///
  /// One statement: a table with 50k rows costs one write, and the usual
  /// drain does the rest. `seq` continues above everything queued, so the
  /// backfill never overtakes a row that is already waiting.
  Future<void> enqueueAll({
    required SourceBinding binding,
    required String userId,
    required DateTime now,
  }) async {
    final id = _name(binding.idColumn);
    final userColumn = binding.userColumn;
    final variables = <Variable<Object>>[
      Variable.withString(binding.kind),
      // The scope of a row without an owner, and of tables that have no user
      // column at all.
      Variable.withString(''),
      Variable.withInt(now.toUtc().millisecondsSinceEpoch),
    ];
    final userValue = userColumn == null
        ? '?'
        : 'IFNULL(${_name(userColumn)}, ?)';

    // SQLite needs a WHERE before ON CONFLICT when the values come from a
    // SELECT, or it cannot tell the upsert from a join clause.
    final String where;
    if (userColumn == null) {
      where = '1';
    } else if (userId.isEmpty) {
      where = '(${_name(userColumn)} IS NULL OR ${_name(userColumn)} = ?)';
      variables.add(Variable.withString(''));
    } else {
      where = '${_name(userColumn)} = ?';
      variables.add(Variable.withString(userId));
    }

    final queue = quoteIdentifier(_queue.actualTableName);
    final key = [_q.kind, _q.entityId, _q.userId].map(_name).join(', ');
    final target = [
      _q.kind,
      _q.entityId,
      _q.userId,
      _q.seq,
      _q.enqueuedAtMs,
      _q.tryCount,
      _q.lastError,
      _q.lastTriedAtMs,
      _q.nextAttemptAtMs,
      _q.contentPending,
    ].map(_name).join(', ');

    await _db.customUpdate(
      'INSERT INTO $queue ($target) '
      'SELECT ?, $id, $userValue, '
      '(SELECT IFNULL(MAX(${_name(_q.seq)}), 0) FROM $queue) + '
      'ROW_NUMBER() OVER (ORDER BY $id), '
      '?, 0, NULL, NULL, NULL, 0 '
      'FROM ${quoteIdentifier(binding.table.actualTableName)} '
      'WHERE $where '
      'ON CONFLICT ($key) DO UPDATE SET '
      '${_name(_q.seq)} = excluded.${_name(_q.seq)}, '
      '${_name(_q.enqueuedAtMs)} = excluded.${_name(_q.enqueuedAtMs)}, '
      '${_name(_q.tryCount)} = 0, '
      '${_name(_q.lastError)} = NULL, '
      '${_name(_q.lastTriedAtMs)} = NULL, '
      '${_name(_q.nextAttemptAtMs)} = NULL, '
      '${_name(_q.contentPending)} = excluded.${_name(_q.contentPending)}',
      variables: variables,
      updates: {_queue},
      updateKind: UpdateKind.insert,
    );
  }

  /// The SQL name of [column], quoted — the only way identifiers reach the
  /// statements in this package.
  static String _name(Column<Object> column) => quoteIdentifier(column.name);

  /// Makes every [watchState] stream read again, for the things that
  /// change without a row changing — "a pass has started", "a pass is over".
  void notifyChanged() => _db.markTablesUpdated([_queue]);

  /// The numbers behind [IndexState], in one query.
  ///
  /// It reads from the source tables as well, although it does not select
  /// from them: the trigger that queues a row runs inside SQLite, where
  /// drift cannot see it, so a write to `project_notes` would otherwise not
  /// refresh a count of what is queued. What the engine itself writes —
  /// every acknowledgement, every failure — goes through drift and refreshes
  /// it as a pass progresses.
  Stream<IndexState> watchState({
    required String userId,
    required int maxTryCount,
    required Set<ResultSetImplementation<Table, Object?>> sources,
    required bool Function() isIndexing,
    required bool Function() isPaused,
  }) {
    final lookupTable = lookupTableOf(_db);
    final indexTable = searchIndexTable(_db);
    final SearchLookup l = lookupTable.asDslTable;
    final SearchIndex i = indexTable.asDslTable;
    final lookup = quoteIdentifier(lookupTable.actualTableName);
    final index = quoteIdentifier(indexTable.actualTableName);
    final queue = quoteIdentifier(_queue.actualTableName);
    final owned = '(${_name(_q.userId)} = ? OR ${_name(_q.userId)} = ?)';
    // A kind that is being rebuilt holds two generations of lookup rows.
    // Only the live one is what a user can find, so only it is counted: a
    // status line that doubled its way through a rebuild would be a bug
    // report.
    final documents =
        'SELECT COUNT(*) FROM $lookup l JOIN $index i '
        'ON i.${_name(i.kind)} = l.${_name(l.kind)} '
        'AND i.${_name(i.liveGeneration)} = l.${_name(l.generation)} '
        'WHERE (l.${_name(l.userId)} = ? OR l.${_name(l.userId)} = ?)';
    return _db
        .customSelect(
          'SELECT '
          '($documents) AS documents, '
          '(SELECT COUNT(*) FROM $queue WHERE $owned '
          'AND ${_name(_q.tryCount)} < ?) AS queued, '
          '(SELECT COUNT(*) FROM $queue WHERE $owned '
          'AND ${_name(_q.tryCount)} >= ?) AS stuck, '
          '(SELECT COUNT(*) FROM $queue WHERE $owned '
          'AND ${_name(_q.tryCount)} < ? '
          'AND ${_name(_q.contentPending)} = 1) AS content_pending',
          variables: [
            for (var i = 0; i < 4; i++) ...[
              Variable.withString(userId),
              Variable.withString(''),
              if (i > 0) Variable.withInt(maxTryCount),
            ],
          ],
          readsFrom: {_queue, lookupTable, indexTable, ...sources},
        )
        .watch()
        .map(
          (rows) => IndexState(
            documents: rows.single.read<int>('documents'),
            queued: rows.single.read<int>('queued'),
            stuck: rows.single.read<int>('stuck'),
            contentPending: rows.single.read<int>('content_pending'),
            isIndexing: isIndexing(),
            isPaused: isPaused(),
          ),
        );
  }

  /// Keeps one unlucky row from storing a megabyte of stack trace.
  static String _shorten(String error) =>
      error.length <= 500 ? error : '${error.substring(0, 500)}…';
}
