import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// The queue rows a pass takes next, as SQL — the one read a drain makes for
/// every batch, which is why its plan is spelled out rather than left to the
/// query planner.
///
/// Left to itself the planner reads these rows through the primary key:
/// `kind` is its first column, and without statistics an equality on it
/// looks like it narrows the queue down to a handful of rows. It narrows it
/// down to a whole kind, which is then read and sorted for every batch —
/// 12 ms at 100,000 queued rows, and a first sync that spends more time
/// counting than indexing. A unary `+` on `kind` and `user_id`, SQLite's
/// documented way to keep a term away from an index, leaves `seq` the only
/// indexed column: rows come through `idx_search_queue_seq` in the order a
/// batch takes them, and reading stops at the batch's limit. Unlike
/// `INDEXED BY` it cannot fail — should the index ever be missing, the
/// statement gets slower, not broken.
@internal
final class DueQuery {
  const DueQuery(
    this._queue, {
    required this.userId,
    required this.kinds,
    required this.afterSeq,
    required this.now,
    required this.maxTryCount,
  });

  final TableInfo<SearchQueue, SearchQueueRow> _queue;

  /// Whose rows: this user's and the shared ones (`''`).
  final String userId;

  /// The registered kinds; rows of other kinds wait for the engine that
  /// registers them.
  final Set<String> kinds;

  /// The drain's cursor: only rows queued after it.
  final int afterSeq;

  /// Rows whose backoff runs out later than this are not due yet.
  final DateTime now;

  /// Rows that used up this many attempts are stuck, not due.
  final int maxTryCount;

  /// The next [limit] due rows, oldest first.
  Statement rows({required int limit}) {
    final due = _due();
    final columns = [for (final column in _queue.$columns) _name(column)];
    return (
      sql:
          'SELECT ${columns.join(', ')} FROM ${_table()} WHERE ${due.sql} '
          'ORDER BY ${_name(_q.seq)} LIMIT ?',
      variables: [...due.variables, Variable.withInt(limit)],
    );
  }

  /// How many rows are due, in a column named `due`.
  Statement count() {
    final due = _due();
    return (
      sql: 'SELECT COUNT(*) AS due FROM ${_table()} WHERE ${due.sql}',
      variables: due.variables,
    );
  }

  SearchQueue get _q => _queue.asDslTable;

  String _table() => quoteIdentifier(_queue.actualTableName);

  Statement _due() {
    final owners = userId.isEmpty ? const [''] : [userId, ''];
    final user = '+${_name(_q.userId)}';
    final next = _name(_q.nextAttemptAtMs);
    return (
      sql:
          '${_name(_q.seq)} > ? '
          'AND +${_name(_q.kind)} IN (${[for (final _ in kinds) '?'].join(', ')}) '
          'AND (${[for (final _ in owners) '$user = ?'].join(' OR ')}) '
          'AND ${_name(_q.tryCount)} < ? '
          'AND ($next IS NULL OR $next <= ?)',
      variables: [
        Variable.withInt(afterSeq),
        for (final kind in kinds) Variable.withString(kind),
        for (final owner in owners) Variable.withString(owner),
        Variable.withInt(maxTryCount),
        Variable.withInt(now.toUtc().millisecondsSinceEpoch),
      ],
    );
  }

  static String _name(Column<Object> column) => quoteIdentifier(column.name);
}
