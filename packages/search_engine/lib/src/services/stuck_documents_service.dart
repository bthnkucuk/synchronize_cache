import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/queue_filters.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/models/stuck_document.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// What an app can do about documents that used up their retry budget — the
/// same three verbs the outbox has for operations that are stuck.
@internal
final class StuckDocumentsService {
  StuckDocumentsService({required GeneratedDatabase db, required this._config})
    : _db = db,
      _queue = searchQueueTable(db);

  final GeneratedDatabase _db;
  final TableInfo<SearchQueue, SearchQueueRow> _queue;
  final SearchConfig _config;

  /// The queue rows of [userId] that used up their retry budget.
  Future<List<SearchQueueRow>> _stuckRows({
    required String userId,
    Set<String>? kinds,
  }) {
    final query = _db.select(_queue)
      ..where(
        (t) =>
            ownedBy(t, userId) &
            t.tryCount.isBiggerOrEqualValue(_config.maxTryCount),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.seq)]);
    if (kinds != null) query.where((t) => t.kind.isIn(kinds));
    return query.get();
  }

  /// Gives them a fresh budget, due now. Their last error is kept until an
  /// attempt succeeds, so a list of them still says what went wrong.
  Future<void> retry({required String userId, Set<String>? kinds}) async {
    final query = _db.update(_queue)
      ..where(
        (t) =>
            ownedBy(t, userId) &
            t.tryCount.isBiggerOrEqualValue(_config.maxTryCount),
      );
    if (kinds != null) query.where((t) => t.kind.isIn(kinds));
    await query.write(
      const SearchQueueCompanion(
        tryCount: Value(0),
        nextAttemptAtMs: Value(null),
      ),
    );
  }

  /// Gives up on them: their queue rows go.
  Future<void> drop({required String userId, Set<String>? kinds}) async {
    final query = _db.delete(_queue)
      ..where(
        (t) =>
            ownedBy(t, userId) &
            t.tryCount.isBiggerOrEqualValue(_config.maxTryCount),
      );
    if (kinds != null) query.where((t) => t.kind.isIn(kinds));
    await query.go();
  }

  /// The documents of [userId] (and the shared ones) that are stuck.
  Future<List<StuckDocument>> getStuck({
    required String userId,
    Set<String>? kinds,
  }) async {
    final rows = await _stuckRows(userId: userId, kinds: kinds);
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
}
