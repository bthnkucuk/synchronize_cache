import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// What an app can do about operations that used up their retry budget
/// ([SyncConfig.maxOutboxTryCount]): look at them, give them a new budget, or
/// give up on them.
@immutable
final class StuckOperationsService<DB extends GeneratedDatabase> {
  const StuckOperationsService({
    required this._db,
    required this._outbox,
    required this._transport,
    required this._tables,
    required this._config,
    required this._events,
  });

  final DB _db;
  final OutboxService _outbox;
  final TransportAdapter _transport;
  final Map<String, SyncableTable<dynamic>> _tables;
  final SyncConfig _config;
  final StreamController<SyncEvent> _events;

  /// How many stuck rows [drop] reads at a time.
  static const _dropPageSize = 100;

  /// Operations that reached the stuck threshold, oldest first: all of them,
  /// or with [limit] the oldest [limit].
  Future<List<Op>> getStuck({Set<String>? kinds, int? limit}) =>
      _outbox.getStuck(
        minTryCount: _config.maxOutboxTryCount,
        limit: limit,
        kinds: kinds,
      );

  /// Gives every stuck operation a new retry budget, in one statement.
  Future<void> retry({Set<String>? kinds}) =>
      _outbox.resetStuck(minTryCount: _config.maxOutboxTryCount, kinds: kinds);

  /// Drops the stuck operations and restores their rows from the server; see
  /// `SyncEngine.dropStuckOperations`.
  ///
  /// There is no telling how many rows that is, and each of them waits for
  /// the server, so they are read a page at a time, in `(kind, entity id)`
  /// order, each page starting after the last row of the one before. That
  /// cursor only moves forward: a row the server cannot be asked about right
  /// now keeps its operations, still stuck, and is passed over instead of
  /// coming back on every page, and no row is settled twice. A page names
  /// rows, not operations, so the operations of one row are never split
  /// between two pages.
  Future<void> drop({Set<String>? kinds}) async {
    (String, String)? after;
    while (true) {
      final page = await _stuckRows(kinds: kinds, after: after);
      // Row by row, each one settled on its own: a row that cannot be
      // restored (or an error while trying) does not keep the others.
      for (final (kind, id) in page) {
        await _settle(kind, id);
      }
      if (page.length < _dropPageSize) return;
      after = page.last;
    }
  }

  /// Up to [_dropPageSize] `(kind, entity id)`s that have stuck operations,
  /// in that order: from the first one, or from the one after [after].
  Future<List<(String, String)>> _stuckRows({
    required Set<String>? kinds,
    required (String, String)? after,
  }) async {
    if (kinds != null && kinds.isEmpty) return const [];

    final where = ['${TableColumns.tryCount} >= ?'];
    final variables = <Variable<Object>>[
      Variable.withInt(_config.maxOutboxTryCount),
    ];
    if (kinds != null) {
      final kindList = kinds.toList()..sort();
      final placeholders = List.filled(kindList.length, '?').join(', ');
      where.add('${TableColumns.kind} IN ($placeholders)');
      variables.addAll(kindList.map(Variable.withString));
    }
    if (after case (final kind, final id)) {
      // A row value lets the index seek straight to the cursor. It needs
      // SQLite 3.15; the upserts this package writes already need 3.24.
      where.add('(${TableColumns.kind}, ${TableColumns.entityId}) > (?, ?)');
      variables
        ..add(Variable.withString(kind))
        ..add(Variable.withString(id));
    }
    variables.add(Variable.withInt(_dropPageSize));

    // `idx_sync_outbox_kind_entity` delivers the rows in this order: a page
    // costs one walk along it from the cursor, and nothing is sorted.
    final rows = await _db
        .customSelect(
          'SELECT ${TableColumns.kind}, ${TableColumns.entityId} '
          'FROM ${TableNames.syncOutbox} '
          'WHERE ${where.join(' AND ')} '
          'GROUP BY ${TableColumns.kind}, ${TableColumns.entityId} '
          'ORDER BY ${TableColumns.kind}, ${TableColumns.entityId} '
          'LIMIT ?',
          variables: variables,
        )
        .get();
    return [
      for (final row in rows)
        (
          row.read<String>(TableColumns.kind),
          row.read<String>(TableColumns.entityId),
        ),
    ];
  }

  /// Drops the stuck operations of `(kind, [id])`, as they are now.
  Future<void> _settle(String kind, String id) async {
    final opIds = await _stuckOpIds(kind, id);
    // Retried or dropped since its page was read: nothing left to do.
    if (opIds.isEmpty) return;
    if (await _hasLiveOps(kind, id)) {
      // Newer edits of the same row that are still on their way keep their
      // say: the row is theirs until they are pushed.
      await _outbox.ack(opIds);
    } else {
      await _discard(kind, id, opIds);
    }
  }

  /// The ids of the stuck operations of `(kind, [id])`.
  Future<List<String>> _stuckOpIds(String kind, String id) async {
    final rows = await _db
        .customSelect(
          'SELECT ${TableColumns.opId} FROM ${TableNames.syncOutbox} '
          'WHERE ${TableColumns.kind} = ? AND ${TableColumns.entityId} = ? '
          'AND ${TableColumns.tryCount} >= ?',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(_config.maxOutboxTryCount),
          ],
        )
        .get();
    return [for (final row in rows) row.read<String>(TableColumns.opId)];
  }

  /// Whether `(kind, id)` has operations queued that are not stuck.
  Future<bool> _hasLiveOps(String kind, String id) async {
    final rows = await _db
        .customSelect(
          'SELECT 1 FROM ${TableNames.syncOutbox} '
          'WHERE ${TableColumns.kind} = ? AND ${TableColumns.entityId} = ? '
          'AND ${TableColumns.tryCount} < ? LIMIT 1',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(_config.maxOutboxTryCount),
          ],
        )
        .get();
    return rows.isNotEmpty;
  }

  /// Drops the stuck operations [opIds] of `(kind, id)` and makes the local
  /// row what the server has. Leaves both alone when the server could not be
  /// asked.
  Future<void> _discard(String kind, String id, List<String> opIds) async {
    final tableConfig = _tables[kind];
    if (tableConfig == null) {
      await _outbox.ack(opIds);
      return;
    }

    final FetchResult result;
    try {
      result = await _transport.fetch(kind: kind, id: id);
    } on Object catch (e, st) {
      _events.emit(SyncErrorEvent(SyncPhase.push, e, st));
      return;
    }

    Insertable<dynamic>? serverRow;
    switch (result) {
      case FetchError(:final error, :final stackTrace):
        _events.emit(SyncErrorEvent(SyncPhase.push, error, stackTrace));
        return;
      case FetchSuccess(:final data):
        try {
          serverRow = tableConfig.getInsertable(tableConfig.fromJson(data));
        } on Object catch (e, st) {
          // The server has the row, in a form this app cannot read — a pull
          // skips such a row too. The operations are dropped as asked; the
          // local row cannot be made the server's, and the app is told.
          _reportUnrestoredRow(kind, id, e, st);
        }
      case FetchNotFound():
        break;
    }

    await _db.transaction(() async {
      // An edit made while the server was being asked owns the row now.
      if (!await _hasLiveOps(kind, id)) {
        if (serverRow != null) {
          try {
            await _db.into(tableConfig.table).insertOnConflictUpdate(serverRow);
          } on Object catch (e, st) {
            _reportUnrestoredRow(kind, id, e, st);
          }
        } else if (result is FetchNotFound) {
          try {
            await _deleteLocalRow(tableConfig, id);
          } on Object catch (e, st) {
            _reportUnremovedRow(kind, id, e, st);
          }
        }
      }
      await _outbox.ack(opIds);
    });
  }

  /// Removes the local row of `(kind, [id])`, keyed on the column that holds
  /// the entity id.
  ///
  /// Throws a [DatabaseException] when the table has no such column, so that
  /// the caller reports it and leaves the row alone: a delete keyed on a
  /// guessed column would take rows the user still wants.
  Future<void> _deleteLocalRow(
    SyncableTable<dynamic> tableConfig,
    String id,
  ) async {
    final table = tableConfig.table;
    final idColumn = tableConfig.entityIdColumn;
    if (idColumn == null) {
      throw DatabaseException(
        'Cannot remove the local row of "${tableConfig.kind}" $id, which the '
        'server does not have: table "${table.actualTableName}" has no '
        'single-column primary key and no column named "${SyncFields.id}" to '
        'match the entity id against. The row stays as it is; give the table '
        'a column named "${SyncFields.id}" holding the entity id, or a '
        'single-column primary key.',
      );
    }
    await _db.customUpdate(
      'DELETE FROM "${table.actualTableName}" WHERE "${idColumn.name}" = ?',
      variables: [Variable.withString(id)],
      updates: {table},
      updateKind: UpdateKind.delete,
    );
  }

  /// The operations of `(kind, [id])` were dropped as asked, but the server
  /// has a row this app could not write back.
  void _reportUnrestoredRow(
    String kind,
    String id,
    Object error,
    StackTrace stackTrace,
  ) => _reportRow(
    'Dropped the stuck operations of "$kind" $id, but its row could not be '
    'restored from the server',
    error,
    stackTrace,
  );

  /// The same the other way round: the server does not have the row, so the
  /// local one had to go, and it could not.
  void _reportUnremovedRow(
    String kind,
    String id,
    Object error,
    StackTrace stackTrace,
  ) => _reportRow(
    'Dropped the stuck operations of "$kind" $id, but its row could not be '
    'removed although the server does not have it',
    error,
    stackTrace,
  );

  /// A failure this engine raised itself already says what happened and what
  /// to do, so it reaches the app as it is. Anything else — an app's
  /// `fromJson`, the database — is wrapped in a [ParseException] that says
  /// which row it belongs to, since the bare error rarely names one.
  void _reportRow(String what, Object error, StackTrace stackTrace) {
    _events.emit(
      SyncErrorEvent(
        SyncPhase.push,
        error is SyncException
            ? error
            : ParseException('$what: $error', error, stackTrace),
        stackTrace,
      ),
    );
  }
}
