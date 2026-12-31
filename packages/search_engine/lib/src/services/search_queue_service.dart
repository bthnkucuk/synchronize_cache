import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/due_query.dart';
import 'package:search_engine/src/internal/queue_filters.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/stuck_document.dart';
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

  /// The next rows to index for [userId], oldest first — through the
  /// `seq` index, for the reason [DueQuery] gives.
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
  }) async {
    if (kinds.isEmpty) return const <SearchQueueRow>[];
    final statement = DueQuery(
      _queue,
      userId: userId,
      kinds: kinds,
      afterSeq: afterSeq,
      now: now,
      maxTryCount: maxTryCount,
    ).rows(limit: limit);
    final rows = await _db
        .customSelect(statement.sql, variables: statement.variables)
        .get();
    return [
      for (final row in rows)
        switch (_queue.map(row.data)) {
          final SearchQueueRow mapped => mapped,
          final Future<SearchQueueRow> future => await future,
        },
    ];
  }

  /// How many rows [takeDue] would still take — what a pass reports as the
  /// total it is working through. Read through the same index, so a count
  /// from a cursor near the end of the queue reads only what is left.
  Future<int> countDue({
    required String userId,
    required Set<String> kinds,
    required int afterSeq,
    required DateTime now,
    required int maxTryCount,
  }) async {
    if (kinds.isEmpty) return 0;
    final statement = DueQuery(
      _queue,
      userId: userId,
      kinds: kinds,
      afterSeq: afterSeq,
      now: now,
      maxTryCount: maxTryCount,
    ).count();
    final row = await _db
        .customSelect(statement.sql, variables: statement.variables)
        .getSingle();
    return row.read<int>('due');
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
        _q.userId.equals(userId) &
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

  /// Removes [rows] from the queue guarded by each row's `seq` in one batch.
  Future<void> ackAll(List<SearchQueueRow> rows) async {
    if (rows.isEmpty) return;
    await _db.batch((batch) {
      for (final row in rows) {
        batch.deleteWhere(_queue, (t) => sameRow(t, row));
      }
    });
  }

  /// Notes that the documents of [rows] are written but still owe their
  /// `content` pass, guarded by `seq`, in one batch.
  Future<void> markContentPendingAll(List<SearchQueueRow> rows) async {
    if (rows.isEmpty) return;
    await _db.batch((batch) {
      for (final row in rows) {
        batch.update(
          _queue,
          const SearchQueueCompanion(contentPending: Value(true)),
          where: (t) => sameRow(t, row),
        );
      }
    });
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
    final id = quoteColumn(binding.idColumn);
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
        : 'IFNULL(${quoteColumn(userColumn)}, ?)';

    // SQLite needs a WHERE before ON CONFLICT when the values come from a
    // SELECT, or it cannot tell the upsert from a join clause.
    final String where;
    if (userColumn == null) {
      where = '1';
    } else if (userId.isEmpty) {
      where =
          '(${quoteColumn(userColumn)} IS NULL OR ${quoteColumn(userColumn)} = ?)';
      variables.add(Variable.withString(''));
    } else {
      where =
          '(${quoteColumn(userColumn)} = ? OR '
          '${quoteColumn(userColumn)} IS NULL OR ${quoteColumn(userColumn)} = ?)';
      variables
        ..add(Variable.withString(userId))
        ..add(Variable.withString(''));
    }

    final queue = quoteIdentifier(_queue.actualTableName);
    await _db.customUpdate(
      queueUpsertSql(
        _queue,
        kind: '?',
        entityId: id,
        userId: userValue,
        seq:
            '(SELECT IFNULL(MAX(${quoteColumn(_q.seq)}), 0) FROM $queue) + '
            'ROW_NUMBER() OVER (ORDER BY $id)',
        enqueuedAtMs: '?',
        from: quoteIdentifier(binding.table.actualTableName),
        where: where,
      ),
      variables: variables,
      updates: {_queue},
      updateKind: UpdateKind.insert,
    );
  }

  /// Documents of [userId] (and the shared ones) that exhausted [maxTryCount].
  Future<List<StuckDocument>> getStuck({
    required String userId,
    required int maxTryCount,
    Set<String>? kinds,
  }) async {
    final rows =
        await (_db.select(_queue)
              ..where((t) => _isStuck(t, userId, maxTryCount, kinds))
              ..orderBy([(t) => OrderingTerm(expression: t.seq)]))
            .get();
    return [
      for (final row in rows)
        StuckDocument(
          kind: row.kind,
          id: row.entityId,
          userId: row.userId,
          tryCount: row.tryCount,
          lastError: row.lastError,
          lastTriedAt: switch (row.lastTriedAtMs) {
            final ms? => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
            null => null,
          },
        ),
    ];
  }

  /// Gives stuck documents of [userId] a fresh retry budget, due immediately.
  Future<void> retryStuck({
    required String userId,
    required int maxTryCount,
    Set<String>? kinds,
  }) =>
      (_db.update(
        _queue,
      )..where((t) => _isStuck(t, userId, maxTryCount, kinds))).write(
        const SearchQueueCompanion(
          tryCount: Value(0),
          nextAttemptAtMs: Value(null),
        ),
      );

  /// Drops stuck queue rows of [userId] without removing existing indexed text.
  Future<void> dropStuck({
    required String userId,
    required int maxTryCount,
    Set<String>? kinds,
  }) => (_db.delete(
    _queue,
  )..where((t) => _isStuck(t, userId, maxTryCount, kinds))).go();

  static Expression<bool> _isStuck(
    SearchQueue t,
    String userId,
    int maxTryCount,
    Set<String>? kinds,
  ) {
    final base =
        ownedBy(t, userId) & t.tryCount.isBiggerOrEqualValue(maxTryCount);
    return kinds == null ? base : base & t.kind.isIn(kinds);
  }

  /// Keeps one unlucky row from storing a megabyte of stack trace.
  static String _shorten(String error) =>
      error.length <= 500 ? error : '${error.substring(0, 500)}…';
}
