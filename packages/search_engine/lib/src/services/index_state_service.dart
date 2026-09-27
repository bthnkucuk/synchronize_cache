import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/models/index_state.dart';
import 'package:search_engine/src/tables/search_index.dart';
import 'package:search_engine/src/tables/search_lookup.dart';
import 'package:search_engine/src/tables/search_queue.dart';

/// The numbers behind [IndexState], for `SearchEngine.watchIndexState()`.
///
/// A status line is watched while the engine works hardest: a first sync
/// writes the queue and the lookup table once per batch, hundreds of times,
/// and a count that ran again after each of those writes read the whole
/// queue per batch — more time counting than indexing. So the counts are
/// read at most once per `SearchConfig.watchThrottle`, always once more
/// after the last write, and in one pass over the queue when they are.
@internal
final class IndexStateService {
  IndexStateService(this._db, {required this._throttle});

  final GeneratedDatabase _db;
  final Duration _throttle;

  /// The state of [userId], now and whenever it changes.
  ///
  /// Two things change it. Writes to the queue, to the index or to one of
  /// [sources] — a trigger queues a row inside SQLite, where drift cannot
  /// see it, so a write to an indexed table has to count as a write to the
  /// queue — are throttled. [engineChanges] are what no table holds: a pass
  /// started or ended, indexing was paused or resumed. There are a few of
  /// those per pass, and a status line that showed a pause a throttle late
  /// would look broken, so they are read at once.
  Stream<IndexState> watch({
    required String userId,
    required int maxTryCount,
    required Set<ResultSetImplementation<Table, Object?>> sources,
    required Stream<void> engineChanges,
    required bool Function() isIndexing,
    required bool Function() isPaused,
  }) {
    final statement = stateStatement(userId: userId, maxTryCount: maxTryCount);
    final writes = _db
        .tableUpdates(
          TableUpdateQuery.onAllTables({
            searchQueueTable(_db),
            lookupTableOf(_db),
            searchIndexTable(_db),
            ...sources,
          }),
        )
        .throttleTime(_throttle, trailing: true, leading: false);
    return Rx.merge<void>([Stream<void>.value(null), writes, engineChanges])
        .asyncMap(
          (_) => _db
              .customSelect(statement.sql, variables: statement.variables)
              .getSingle(),
        )
        .map(
          (row) => IndexState(
            documents: row.read<int>('documents'),
            queued: row.read<int>('queued'),
            stuck: row.read<int>('stuck'),
            contentPending: row.read<int>('content_pending'),
            isIndexing: isIndexing(),
            isPaused: isPaused(),
          ),
        )
        .distinct();
  }

  /// The one statement behind [watch]. Visible to the tests that check its
  /// plan and its numbers.
  ///
  /// The queue is read once, with a filtered count per number, where three
  /// counts read it three times. A kind that is being rebuilt for a user
  /// holds two generations of their lookup rows; only the live one is what
  /// they can find, so only it is counted — a status line that doubled its
  /// way through a rebuild would be a bug report.
  @visibleForTesting
  Statement stateStatement({required String userId, required int maxTryCount}) {
    final lookup = lookupTableOf(_db);
    final index = searchIndexTable(_db);
    final queue = searchQueueTable(_db);
    final SearchLookup l = lookup.asDslTable;
    final SearchIndex i = index.asDslTable;
    final SearchQueue q = queue.asDslTable;
    final tries = _name(q.tryCount);
    final documents =
        'SELECT COUNT(*) FROM ${quoteIdentifier(lookup.actualTableName)} l '
        'JOIN ${quoteIdentifier(index.actualTableName)} i '
        'ON i.${_name(i.kind)} = l.${_name(l.kind)} '
        'AND i.${_name(i.userId)} = l.${_name(l.userId)} '
        'AND i.${_name(i.liveGeneration)} = l.${_name(l.generation)} '
        'WHERE (l.${_name(l.userId)} = ? OR l.${_name(l.userId)} = ?)';
    return (
      sql:
          'SELECT ($documents) AS documents, '
          'COUNT(*) FILTER (WHERE $tries < ?) AS queued, '
          'COUNT(*) FILTER (WHERE $tries >= ?) AS stuck, '
          'COUNT(*) FILTER (WHERE $tries < ? '
          'AND ${_name(q.contentPending)} = 1) AS content_pending '
          'FROM ${quoteIdentifier(queue.actualTableName)} '
          'WHERE (${_name(q.userId)} = ? OR ${_name(q.userId)} = ?)',
      variables: [
        Variable.withString(userId),
        Variable.withString(''),
        for (var i = 0; i < 3; i++) Variable.withInt(maxTryCount),
        Variable.withString(userId),
        Variable.withString(''),
      ],
    );
  }

  static String _name(Column<Object> column) => quoteIdentifier(column.name);
}
