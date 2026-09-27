import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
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
