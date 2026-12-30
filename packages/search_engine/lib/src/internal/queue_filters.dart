import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// The queue rows of [userId], the shared ones (`user_id = ''`) included —
/// what "this user's documents" means everywhere in the engine.
@internal
Expression<bool> ownedBy(SearchQueue table, String userId) => userId.isEmpty
    ? table.userId.equals('')
    : table.userId.equals(userId) | table.userId.equals('');

/// Exactly the row that was read, `seq` and all: every write the engine makes
/// to a queue row is conditional on it still being that version.
@internal
Expression<bool> sameRow(SearchQueue table, SearchQueueRow row) =>
    table.kind.equals(row.kind) &
    table.entityId.equals(row.entityId) &
    table.userId.equals(row.userId) &
    table.seq.equals(row.seq);

/// Shared `INSERT INTO search_queue (...) SELECT ... ON CONFLICT DO UPDATE`
/// statement used by both `SearchQueueService.enqueueAll` and
/// `SearchTriggerService`, keeping the 10-column list and conflict reset
/// clause in one place.
@internal
String queueUpsertSql(
  TableInfo<SearchQueue, SearchQueueRow> queueTable, {
  required String kind,
  required String entityId,
  required String userId,
  required String seq,
  required String enqueuedAtMs,
  String? from,
  required String where,
}) {
  final q = queueTable.asDslTable;
  String name(Column<Object> column) => quoteIdentifier(column.name);
  final table = quoteIdentifier(queueTable.actualTableName);
  final target = [
    q.kind,
    q.entityId,
    q.userId,
    q.seq,
    q.enqueuedAtMs,
    q.tryCount,
    q.lastError,
    q.lastTriedAtMs,
    q.nextAttemptAtMs,
    q.contentPending,
  ].map(name).join(', ');
  final key = [q.kind, q.entityId, q.userId].map(name).join(', ');
  final fromClause = from == null ? '' : 'FROM $from ';

  return 'INSERT INTO $table ($target) '
      'SELECT $kind, $entityId, $userId, $seq, '
      '$enqueuedAtMs, 0, NULL, NULL, NULL, 0 '
      '${fromClause}WHERE $where '
      'ON CONFLICT ($key) DO UPDATE SET '
      '${name(q.seq)} = excluded.${name(q.seq)}, '
      '${name(q.enqueuedAtMs)} = excluded.${name(q.enqueuedAtMs)}, '
      '${name(q.tryCount)} = 0, '
      '${name(q.lastError)} = NULL, '
      '${name(q.lastTriedAtMs)} = NULL, '
      '${name(q.nextAttemptAtMs)} = NULL, '
      '${name(q.contentPending)} = excluded.${name(q.contentPending)}';
}
