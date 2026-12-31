import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/cursor.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/internal/timestamp_codec.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/tables/cursors.drift.dart';
import 'package:offline_first_sync_drift/src/tables/meta.drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Service owning all reads and mutations on `sync_cursors` and `sync_meta`.
@immutable
final class const CursorService(final SyncDatabaseMixin _db) {
  TableInfo<Table, SyncCursorData> get _cursors => _db.syncCursorsTable;
  TableInfo<Table, SyncMetaData> get _meta => _db.syncMetaTable;

  /// Gets the pagination cursor for [kind], or null if never synced.
  Future<Cursor?> get(String kind) async => (await getMany({kind}))[kind];

  /// Gets pagination cursors for multiple [kinds] in one query (chunked by
  /// [maxSqlVariables]).
  Future<Map<String, Cursor>> getMany(Set<String> kinds) async {
    if (kinds.isEmpty) return const {};
    return guardDb(() async {
      final kindList = kinds.toList(growable: false)..sort();
      final result = <String, Cursor>{};
      for (final chunk in kindList.slices(maxSqlVariables)) {
        final rows = await _db
            .customSelect(
              'SELECT ${TableColumns.kind}, ${TableColumns.ts}, '
              '${TableColumns.lastId} '
              'FROM ${TableNames.syncCursors} '
              'WHERE ${TableColumns.kind} IN (${sqlPlaceholders(chunk.length)})',
              variables: [for (final k in chunk) Variable.withString(k)],
              readsFrom: {_cursors},
            )
            .get();
        for (final row in rows) {
          result[row.read<String>(TableColumns.kind)] = Cursor(
            ts: decodeTimestamp(row.read<int>(TableColumns.ts)),
            lastId: row.read<String>(TableColumns.lastId),
          );
        }
      }
      return result;
    });
  }

  /// Save cursor for an entity kind.
  ///
  /// The timestamp keeps its microseconds: it is the lower bound of the next
  /// pull, and truncated to milliseconds it pointed just before the last row
  /// of a server with microsecond versions, which every pull then delivered
  /// again.
  Future<void> set(String kind, Cursor cursor) => guardDb(
    () => _db
        .into(_cursors)
        .insertOnConflictUpdate(
          SyncCursorsCompanion.insert(
            kind: kind,
            ts: encodeTimestamp(cursor.ts),
            lastId: cursor.lastId,
          ),
        ),
  );

  /// Resets the pagination cursor for [kind] back to the epoch.
  Future<void> reset(String kind) => set(
    kind,
    Cursor(ts: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true), lastId: ''),
  );

  /// Deletes cursors for all specified [kinds].
  Future<void> resetAll(Set<String> kinds) => guardDb(
    () => _db.writeWhereIn(
      'DELETE FROM ${TableNames.syncCursors} WHERE ${TableColumns.kind}',
      kinds,
      _cursors,
      UpdateKind.delete,
    ),
  );

  /// Reads both global full-resync metadata keys from `sync_meta` in 1 query.
  @internal
  Future<({DateTime? lastFullResync, bool inProgress})> getFullResyncState() =>
      guardDb(() async {
        final rows = await _db
            .customSelect(
              'SELECT ${TableColumns.key}, ${TableColumns.value} '
              'FROM ${TableNames.syncMeta} '
              'WHERE ${TableColumns.key} IN (?, ?)',
              variables: [
                Variable.withString(MetaKeys.fullResync),
                Variable.withString(MetaKeys.fullResyncInProgress),
              ],
              readsFrom: {_meta},
            )
            .get();
        DateTime? last;
        var inProgress = false;
        for (final row in rows) {
          final key = row.read<String>(TableColumns.key);
          if (key == MetaKeys.fullResync) {
            final encoded = int.tryParse(row.read<String>(TableColumns.value));
            if (encoded != null) last = decodeTimestamp(encoded);
          } else if (key == MetaKeys.fullResyncInProgress) {
            inProgress = true;
          }
        }
        return (lastFullResync: last, inProgress: inProgress);
      });

  /// Gets the timestamp of the last completed full resync.
  Future<DateTime?> getLastFullResync() => guardDb(() async {
    final raw = await _getMeta(MetaKeys.fullResync);
    final encoded = raw == null ? null : int.tryParse(raw);
    return encoded == null ? null : decodeTimestamp(encoded);
  });

  /// Saves the timestamp of the last completed full resync.
  Future<void> setLastFullResync(DateTime timestamp) => guardDb(
    () =>
        _setMeta(MetaKeys.fullResync, '${encodeTimestamp(timestamp.toUtc())}'),
  );

  /// Whether a full resync started and did not yet finish.
  Future<bool> isFullResyncInProgress() => guardDb(
    () async => await _getMeta(MetaKeys.fullResyncInProgress) != null,
  );

  /// Marks a full resync as in progress (since [at]) or completed.
  Future<void> setFullResyncInProgress({
    required bool inProgress,
    DateTime? at,
  }) => guardDb(() {
    if (inProgress) {
      return _setMeta(
        MetaKeys.fullResyncInProgress,
        '${encodeTimestamp((at ?? DateTime.now()).toUtc())}',
      );
    }
    return _deleteMeta(MetaKeys.fullResyncInProgress);
  });

  /// The user this database's sync was claimed for ([claimOwner]), or
  /// null while nobody claimed it.
  Future<String?> getOwner() => guardDb(() => _getMeta(MetaKeys.owner));

  /// Claims this database's sync for [owner] — a stable id of the signed-in
  /// user — or checks that it is theirs: the first claim is kept, and a
  /// claim for anybody else throws a [DatabaseOwnerException] and changes
  /// nothing.
  ///
  /// The outbox and the cursors have no user column. A database opened for
  /// another user than the one it was first used for would push the first
  /// user's queued changes with the second one's credentials, and pull the
  /// second one's rows into the first one's tables. A database per user is
  /// the answer; this makes a mistake in that loud. Call it right after
  /// opening a user's database, before anything shows or writes it; an
  /// engine made with `SyncEngine(owner:)` does the same before its first
  /// sync.
  ///
  /// The claim is a row of `sync_meta` (key [MetaKeys.owner]): a database
  /// synced before it was ever claimed is claimed by the first call, and a
  /// wipe that hands the database to another user empties `sync_meta` along
  /// with `sync_cursors`. An [ArgumentError] for an empty [owner].
  Future<void> claimOwner(String owner) async {
    if (owner.isEmpty) {
      throw ArgumentError.value(owner, 'owner', 'must not be empty');
    }
    await guardDb(() async {
      final claimed = await _db.writeInTransaction(() async {
        await _db.customInsert(
          'INSERT INTO ${TableNames.syncMeta} '
          '(${TableColumns.key}, ${TableColumns.value}) VALUES (?, ?) '
          'ON CONFLICT(${TableColumns.key}) DO NOTHING',
          variables: [
            Variable.withString(MetaKeys.owner),
            Variable.withString(owner),
          ],
          updates: {_meta},
        );
        return _getMeta(MetaKeys.owner);
      });
      if (claimed != null && claimed != owner) {
        throw DatabaseOwnerException(owner: claimed, requestedBy: owner);
      }
    });
  }

  Future<String?> _getMeta(String key) async {
    final rows = await _db
        .customSelect(
          'SELECT ${TableColumns.value} FROM ${TableNames.syncMeta} '
          'WHERE ${TableColumns.key} = ?',
          variables: [Variable.withString(key)],
          readsFrom: {_meta},
        )
        .get();
    return rows.isEmpty ? null : rows.first.read<String>(TableColumns.value);
  }

  Future<void> _setMeta(String key, String value) => _db
      .into(_meta)
      .insertOnConflictUpdate(SyncMetaCompanion.insert(key: key, value: value));

  Future<int> _deleteMeta(String key) => _db.customUpdate(
    'DELETE FROM ${TableNames.syncMeta} WHERE ${TableColumns.key} = ?',
    variables: [Variable.withString(key)],
    updates: {_meta},
    updateKind: UpdateKind.delete,
  );
}
