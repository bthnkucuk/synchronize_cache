import 'dart:async';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/services/cursor_service.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_writer.dart';
import 'package:offline_first_sync_drift/src/tables/outbox.drift.dart';
import 'package:offline_first_sync_drift/src/tables/sync_data_classes.dart';

/// Callback invoked after a successful, durable outbox enqueue for [kind].
///
/// Used by `SyncEngine` to wire the optional `pushOnEnqueue` debounce. The
/// callback is fired by `SyncEntityWriter` only after the enclosing local
/// write/transaction (if any) has committed, so it is safe to schedule
/// follow-up work that assumes the outbox row is durable.
typedef OnOutboxCommittedCallback = void Function(String kind);

/// Mixin for databases with synchronization support.
///
/// Usage:
/// 1. Add to `@DriftDatabase`:
///    `include: {'package:offline_first_sync_drift/src/sync_tables.drift'}`
/// 2. Add `with SyncDatabaseMixin` to your database class.
///
/// Drift will automatically include the `sync_outbox`, `sync_cursors`, and
/// `sync_meta` tables.
mixin SyncDatabaseMixin on GeneratedDatabase {
  final Object _txZoneKey = Object();

  TableInfo<Table, SyncOutboxData>? _outboxTable;
  TableInfo<Table, SyncCursorData>? _cursorsTable;
  TableInfo<Table, SyncMetaData>? _metaTable;

  /// Who hears of a durable enqueue: [addOutboxCommittedListener].
  final List<OnOutboxCommittedCallback> _outboxCommittedListeners = [];

  /// Service for reading and mutating `sync_outbox`.
  OutboxService get outbox => OutboxService(this);

  /// Service for reading and mutating `sync_cursors` and `sync_meta`.
  CursorService get cursors => CursorService(this);

  TableInfo<Table, R> _syncTable<R>(String tableName, String typeName) =>
      allTables.whereType<TableInfo<Table, R>>().firstWhere(
        (t) => t.actualTableName == tableName,
        orElse: () => throw StateError(
          '$typeName table not found. Add '
          "include: {'package:offline_first_sync_drift/src/sync_tables.drift'} "
          'to your @DriftDatabase annotation.',
        ),
      );

  /// Drift table handle for `sync_outbox`.
  @internal
  TableInfo<Table, SyncOutboxData> get syncOutboxTable =>
      _outboxTable ??= _syncTable(TableNames.syncOutbox, 'SyncOutbox');

  /// Drift table handle for `sync_cursors`.
  @internal
  TableInfo<Table, SyncCursorData> get syncCursorsTable =>
      _cursorsTable ??= _syncTable(TableNames.syncCursors, 'SyncCursors');

  /// Drift table handle for `sync_meta`.
  @internal
  TableInfo<Table, SyncMetaData> get syncMetaTable =>
      _metaTable ??= _syncTable(TableNames.syncMeta, 'SyncMeta');

  /// Calls [listener] with the kind of every operation a `SyncEntityWriter`
  /// or `OutboxService` queues, once the write that queued it has committed —
  /// see [OnOutboxCommittedCallback].
  ///
  /// Every `SyncEngine` made over this database adds one (its
  /// `SyncConfig.pushOnEnqueue` push, which follows its own kinds only) and
  /// removes it when it is disposed, so two engines on one database — the
  /// session's and one with a transport of its own for a kind, say — each
  /// push after their own writes.
  ///
  /// Listeners are called in the order they were added; one added twice is
  /// called twice.
  void addOutboxCommittedListener(OnOutboxCommittedCallback listener) =>
      _outboxCommittedListeners.add(listener);

  /// Stops calling [listener] — the one added last, when it was added more
  /// than once. Nothing happens for a listener that was never added.
  void removeOutboxCommittedListener(OnOutboxCommittedCallback listener) {
    final index = _outboxCommittedListeners.lastIndexOf(listener);
    if (index >= 0) _outboxCommittedListeners.removeAt(index);
  }

  /// Internal: invoked by `SyncEntityWriter` and `OutboxService` after a
  /// durable enqueue; calls every listener. Safe to call when nobody listens.
  ///
  /// A listener that throws does not keep the others from hearing of the
  /// enqueue: every one is called, and the first error is thrown afterwards
  /// — to the caller of the write, which committed.
  void notifyOutboxCommitted(String kind) {
    (Object, StackTrace)? failed;
    for (final listener in [..._outboxCommittedListeners]) {
      try {
        listener(kind);
      } on Object catch (e, st) {
        failed ??= (e, st);
      }
    }
    if (failed case (final e, final st)) Error.throwWithStackTrace(e, st);
  }

  _TxFrame? get _activeTxFrame => switch (Zone.current[_txZoneKey]) {
    final _TxFrame frame when frame.active => frame,
    _ => null,
  };

  /// Defers [notifyOutboxCommitted] until the enclosing transaction commits,
  /// or fires it immediately when outside one.
  @internal
  void markOutboxEnqueued(String kind) {
    if (_activeTxFrame case final frame?) {
      frame.committedKinds.add(kind);
    } else {
      notifyOutboxCommitted(kind);
    }
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) async {
    _TxFrame? parent;
    Zone? escapeZone;
    if (Zone.current[_txZoneKey] case final _TxFrame current) {
      if (current.active) {
        parent = current;
      } else {
        var stale = current;
        while (stale.parent != null && !stale.parent!.active) {
          stale = stale.parent!;
        }
        parent = stale.parent;
        escapeZone = stale.entryZone;
      }
    }
    final frame = _TxFrame(parent, escapeZone ?? Zone.current);
    Future<T> run() => super.transaction(
      () => runZoned(action, zoneValues: {_txZoneKey: frame}),
      requireNew: requireNew,
    );
    final T result;
    try {
      result = await (escapeZone == null ? run() : escapeZone.run(run));
    } finally {
      frame.active = false;
    }
    if (parent != null && parent.active) {
      parent.committedKinds.addAll(frame.committedKinds);
    } else if (frame.committedKinds.isNotEmpty) {
      _notifyAllCommitted(frame.committedKinds);
    }
    return result;
  }

  void _notifyAllCommitted(List<String> kinds) {
    (Object, StackTrace)? failed;
    for (final kind in kinds) {
      try {
        notifyOutboxCommitted(kind);
      } on Object catch (e, st) {
        failed ??= (e, st);
      }
    }
    if (failed case (final e, final st)) Error.throwWithStackTrace(e, st);
  }

  /// Runs [action] in a single transaction, reusing an active transaction on
  /// this database without opening a nested SQLite `SAVEPOINT`. Deferred
  /// outbox-committed notifications fire only after the outermost transaction
  /// commits.
  Future<T> writeInTransaction<T>(Future<T> Function() action) =>
      _activeTxFrame != null ? action() : transaction(action);

  /// Creates the outbox indexes on a database that does not have them yet.
  ///
  /// New databases get them from `Migrator.createAll()`. A database that was
  /// created by an older version of this package has the `sync_outbox` table
  /// without them; every statement is `CREATE INDEX IF NOT EXISTS`, so calling
  /// this is safe at any time, any number of times, and next to a migration
  /// that creates the same indexes. `SyncEngine` calls it before its first
  /// sync; call it from `onUpgrade` if you verify your schema after
  /// migrations.
  Future<void> ensureSyncIndexes() async {
    for (final index in [
      idxSyncOutboxKindTs,
      idxSyncOutboxTs,
      idxSyncOutboxKindEntity,
      idxSyncOutboxTryKind,
    ]) {
      for (final sql in index.createStatementsByDialect.values) {
        await customStatement(sql);
      }
    }
  }

  /// Deletes rows from `sync_outbox` matching the SQL [where] predicate and
  /// notifies Drift stream queries watching `sync_outbox`.
  ///
  /// Pass dynamic values via `?` bind placeholders in [where] and matching
  /// [variables] rather than interpolating untrusted text into SQL. Throws
  /// [ArgumentError] if [where] is blank.
  Future<int> purgeOutboxWhere(
    String where, {
    List<Variable<Object>> variables = const [],
  }) {
    if (where.trim().isEmpty) {
      throw ArgumentError.value(where, 'where', 'must not be empty');
    }
    return customUpdate(
      'DELETE FROM ${TableNames.syncOutbox} WHERE $where',
      variables: variables,
      updates: {syncOutboxTable},
      updateKind: UpdateKind.delete,
    );
  }

  /// Enqueues an outbox-only JSON upsert with text validation and post-commit
  /// `pushOnEnqueue` notification.
  Future<void> enqueueRawJson({
    required String kind,
    required String id,
    required Map<String, Object?> payloadJson,
    String? opId,
    DateTime? localTimestamp,
    DateTime? baseUpdatedAt,
    Set<String>? changedFields,
    bool coalesce = true,
  }) => SyncWriter(this, coalesce: coalesce).enqueueUpsert(
    kind: kind,
    id: id,
    payloadJson: payloadJson,
    opId: opId,
    localTimestamp: localTimestamp,
    baseUpdatedAt: baseUpdatedAt,
    changedFields: changedFields,
  );

  /// The user this database's sync was claimed for ([claimSyncOwner]), or
  /// null while nobody claimed it.
  Future<String?> getSyncOwner() => cursors.getOwner();

  /// Claims this database's sync for [owner] — a stable id of the signed-in
  /// user — or checks that it is theirs: the first claim is kept, and a
  /// claim for anybody else throws a `DatabaseOwnerException` and changes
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
  /// with `sync_cursors`. Throws an [ArgumentError] for an empty [owner].
  Future<void> claimSyncOwner(String owner) => cursors.claimOwner(owner);

  /// Clear data from syncable tables.
  /// [tableNames] - table names to clear.
  Future<void> clearSyncableTables(List<String> tableNames) async {
    for (final name in tableNames) {
      await customUpdate(
        'DELETE FROM ${quoteSqlIdentifier(name)}',
        // Without this the app's `watch()` queries keep showing the rows
        // that were just wiped — for good when the pull brings nothing.
        updates: {
          ?allTables.where((t) => t.actualTableName == name).firstOrNull,
        },
        updateKind: UpdateKind.delete,
      );
    }
  }

  /// Executes `[sqlPrefix] IN (?, ?, ...)` in chunks of [maxSqlVariables],
  /// telling drift which [table] changed.
  ///
  /// `customStatement` runs the SQL but reports nothing, so stream queries
  /// on that table (`watchPendingCount`, an app's own `watch()` on the outbox
  /// for per-item sync states, …) were never re-run: after a successful sync
  /// the pending count and everything derived from it stayed as they were
  /// until the app restarted.
  @internal
  Future<int> writeWhereIn(
    String sqlPrefix,
    Iterable<String> values,
    TableInfo<Table, Object?> table,
    UpdateKind kind,
  ) async {
    var affected = 0;
    for (final chunk in values.toSet().toList().slices(maxSqlVariables)) {
      affected += await customUpdate(
        '$sqlPrefix IN (${sqlPlaceholders(chunk.length)})',
        variables: [for (final item in chunk) Variable.withString(item)],
        updates: {table},
        updateKind: kind,
      );
    }
    return affected;
  }
}

final class _TxFrame {
  _TxFrame(this.parent, this.entryZone);

  final _TxFrame? parent;
  final Zone entryZone;
  final List<String> committedKinds = [];
  bool active = true;
}
