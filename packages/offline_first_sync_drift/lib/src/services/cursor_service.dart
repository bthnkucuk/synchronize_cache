import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/cursor.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';

/// Service for synchronization cursors.
@immutable
final class const CursorService(final SyncDatabaseMixin _db) {
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e, st) {
      throw DatabaseException.fromError(e, st);
    }
  }

  /// Get cursor for an entity kind.
  Future<Cursor?> get(String kind) => _guard(() => _db.getCursor(kind));

  /// Get cursors for multiple entity kinds in a single query.
  Future<Map<String, Cursor>> getMany(Set<String> kinds) =>
      _guard(() => _db.getCursors(kinds));

  /// Save cursor for an entity kind.
  Future<void> set(String kind, Cursor cursor) =>
      _guard(() => _db.setCursor(kind, cursor));

  /// Reset cursor for an entity kind.
  Future<void> reset(String kind) => set(
    kind,
    Cursor(ts: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true), lastId: ''),
  );

  /// Reset all cursors (except service cursors).
  Future<void> resetAll(Set<String> kinds) =>
      _guard(() => _db.resetAllCursors(kinds));

  /// Get timestamp of the last full resync.
  Future<DateTime?> getLastFullResync() =>
      _guard(() async => (await _db.getCursor(CursorKinds.fullResync))?.ts);

  /// Whether a full resync started and did not finish (the app was closed,
  /// the connection dropped, a page failed).
  Future<bool> isFullResyncInProgress() => _guard(
    () async => await _db.getCursor(CursorKinds.fullResyncInProgress) != null,
  );

  /// Marks a full resync as under way (since [at], now by default), or as
  /// finished.
  Future<void> setFullResyncInProgress({
    required bool inProgress,
    DateTime? at,
  }) => _guard(() {
    if (inProgress) {
      return _db.setCursor(
        CursorKinds.fullResyncInProgress,
        Cursor(ts: (at ?? DateTime.now()).toUtc(), lastId: ''),
      );
    }
    return _db.resetAllCursors({CursorKinds.fullResyncInProgress});
  });

  /// Save timestamp of the last full resync.
  Future<void> setLastFullResync(DateTime timestamp) =>
      set(CursorKinds.fullResync, Cursor(ts: timestamp.toUtc(), lastId: ''));
}
