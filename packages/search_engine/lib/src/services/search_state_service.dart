import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/tables/search_state.dart';
import 'package:search_engine/src/tables/search_state.drift.dart';

/// What the engine has already indexed, per `(user, kind)` — the search-side
/// counterpart of `sync_cursors`.
///
/// A missing row is what makes the first `start()` of a user queue every row
/// they own, and a row with another `indexVersion` is what makes a new
/// release of an app build its documents again.
@internal
final class SearchStateService {
  SearchStateService(this._db) : _state = searchStateTable(_db);

  final GeneratedDatabase _db;
  final TableInfo<SearchState, SearchStateRow> _state;

  /// What the engine has already indexed for [userIds] — the current user
  /// and `''`, the scope of tables without a user column.
  Future<List<SearchStateRow>> statesOf(Set<String> userIds) =>
      (_db.select(_state)..where((t) => t.userId.isIn(userIds))).get();

  /// The state of one `(user, kind)` pair, or `null` when it was never
  /// indexed.
  Future<SearchStateRow?> readState({
    required String userId,
    required String kind,
  }) =>
      (_db.select(_state)
            ..where((t) => t.userId.equals(userId) & t.kind.equals(kind)))
          .getSingleOrNull();

  /// Records that `(userId, kind)` has been queued for [indexVersion].
  Future<void> writeState({
    required String userId,
    required String kind,
    required int indexVersion,
    required DateTime at,
  }) => _db
      .into(_state)
      .insertOnConflictUpdate(
        SearchStateCompanion.insert(
          userId: userId,
          kind: kind,
          indexVersion: indexVersion,
          backfilledAtMs: at.toUtc().millisecondsSinceEpoch,
        ),
      );

  /// Forgets a kind for every user — what a rebuild does, because its swap
  /// throws away the documents of the users that were not signed in.
  Future<void> forgetKindEverywhere(String kind) async {
    await (_db.delete(_state)..where((t) => t.kind.equals(kind))).go();
  }

  /// Forgets everything about [userId].
  Future<void> forgetUser(String userId) async {
    await (_db.delete(_state)..where((t) => t.userId.equals(userId))).go();
  }

  /// Forgets one `(user, kind)` pair — a kind that is no longer registered.
  Future<void> forgetKind({
    required String userId,
    required String kind,
  }) async {
    await (_db.delete(
      _state,
    )..where((t) => t.userId.equals(userId) & t.kind.equals(kind))).go();
  }
}
