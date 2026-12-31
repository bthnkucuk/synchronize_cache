import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/own_kinds.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/services/outbox_service.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/sync_events.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';
import 'package:offline_first_sync_drift/src/transport_adapter.dart';

/// What an app can do about operations that used up their retry budget
/// ([SyncConfig.maxOutboxTryCount]): look at them, give them a new budget, or
/// give up on them.
@immutable
final class const StuckOperationsService<DB extends SyncDatabaseMixin>({
  required final DB _db,
  required final OutboxService _outbox,
  required final TransportAdapter _transport,
  required final Map<String, SyncableTable<dynamic>> _tables,
  required final Set<String> _ownKinds,
  required final SyncConfig _config,
  required final StreamController<SyncEvent> _events,
}) {
  /// How many stuck rows [drop] reads at a time.
  static const _dropPageSize = 100;

  /// Operations that reached the stuck threshold, oldest first: all of them,
  /// or with [limit] the oldest [limit].
  ///
  /// Here and in [retry] and [drop], only the kinds this service owns
  /// (table-backed and outbox-only) — the ones in [kinds] when given, and
  /// naming another is an [ArgumentError]: another engine's stuck operations
  /// on the same database are that engine's to show, retry or drop.
  Future<List<Op>> getStuck({Set<String>? kinds, int? limit}) =>
      _outbox.getStuck(
        minTryCount: _config.maxOutboxTryCount,
        limit: limit,
        kinds: ownKindsOf(_ownKinds, kinds, 'kinds'),
      );

  /// Gives every stuck operation a new retry budget, in one statement.
  Future<void> retry({Set<String>? kinds}) async => _outbox.resetStuck(
    minTryCount: _config.maxOutboxTryCount,
    kinds: ownKindsOf(_ownKinds, kinds, 'kinds'),
  );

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
    final own = ownKindsOf(_ownKinds, kinds, 'kinds');
    // Outbox-only kinds have no local row to fetch/restore: bulk-delete their
    // stuck ops in one statement instead of 3N queries.
    final outboxOnly = {
      for (final kind in own)
        if (!_tables.containsKey(kind)) kind,
    };
    if (outboxOnly.isNotEmpty) {
      await _outbox.deleteStuck(
        minTryCount: _config.maxOutboxTryCount,
        kinds: outboxOnly,
      );
    }

    final tableBacked = {
      for (final kind in own)
        if (_tables.containsKey(kind)) kind,
    };
    if (tableBacked.isEmpty) return;

    (String, String)? after;
    while (true) {
      final page = await _outbox.stuckEntityPage(
        minTryCount: _config.maxOutboxTryCount,
        kinds: tableBacked,
        limit: _dropPageSize,
        after: after,
      );
      // Row by row, each one settled on its own: a row that cannot be
      // restored (or an error while trying) does not keep the others.
      for (final (kind, id) in page) {
        final stuck = await _outbox.stuckOpsForEntity(
          kind,
          id,
          minTryCount: _config.maxOutboxTryCount,
        );
        // Retried or dropped since its page was read: nothing left to do.
        if (stuck.opIds.isNotEmpty) await _discard(kind, id, stuck);
      }
      if (page.length < _dropPageSize) return;
      after = page.last;
    }
  }

  /// Drops the stuck operations of `(kind, id)` and takes their effect out
  /// of the row: it becomes what the server has — or, when newer operations
  /// of the row are queued, those take over (`OutboxService.handOverEntity`).
  /// Leaves everything alone when the server could not be asked.
  Future<void> _discard(
    String kind,
    String id,
    ({List<String> opIds, DateTime? base}) stuck,
  ) async {
    final tableConfig = _tables[kind];
    if (tableConfig == null) {
      await _outbox.ack(stuck.opIds);
      return;
    }

    final FetchResult result;
    try {
      result = await _transport.fetch(kind: kind, id: id);
    } on Object catch (e, st) {
      _events.emit(
        SyncErrorEvent.of(SyncPhase.push, e, stackTrace: st, kind: kind),
      );
      return;
    }

    Map<String, Object?>? serverJson;
    Insertable<dynamic>? serverRow;
    switch (result) {
      case FetchError(:final error, :final stackTrace):
        _events.emit(
          SyncErrorEvent.of(
            SyncPhase.push,
            error,
            stackTrace: stackTrace,
            kind: kind,
          ),
        );
        return;
      case FetchSuccess(:final data):
        // Asked for this row, the server may answer with another: it is not
        // written over that one (security pass, 2026-10-02). Parse once.
        final parsed = parseServerRow(tableConfig, id, data);
        if (parsed.unusable case final why?) {
          _reportUnrestoredRow(
            kind,
            id,
            FormatException("The server's answer is not the row: $why"),
            StackTrace.current,
          );
        } else if (parsed.parseError case (final e, final st)) {
          // The server has the row, in a form this app cannot read — a pull
          // skips such a row too. The operations are dropped as asked; the
          // local row cannot be made the server's, and the app is told.
          _reportUnrestoredRow(kind, id, e, st);
        } else {
          serverRow = parsed.insertable;
          serverJson = data;
        }
      case FetchNotFound():
        break;
    }

    await _db.writeInTransaction(() async {
      await _outbox.ack(stuck.opIds);
      // Read here: an edit made while the server was being asked counts.
      final handover = await _outbox.handOverEntity(
        kind,
        id,
        maxTryCountExclusive: _config.maxOutboxTryCount,
        base: stuck.base,
        serverRow: serverJson,
      );
      if (handover.hasLater) {
        final server = serverJson;
        final fields = handover.combinedChangedFields;
        if (server != null && fields != null) {
          try {
            final local = await _localJson(tableConfig, id);
            if (local != null) {
              final row = overlayChangedFields(server, local, fields);
              await _db
                  .into(tableConfig.table)
                  .insertOnConflictUpdate(
                    tableConfig.serverRow(tableConfig.fromJson(row)),
                  );
            }
          } on Object catch (e, st) {
            _reportUnrestoredRow(kind, id, e, st);
          }
        }
        return;
      }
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
          _reportRow(
            kind,
            'Dropped the stuck operations of "$kind" $id, but its row could '
            'not be removed although the server does not have it',
            e,
            st,
          );
        }
      }
    });
  }

  /// The local row of `(tableConfig, id)` as JSON ([SyncableTable.toJson]),
  /// or null when there is none or the table cannot pick it out.
  Future<Map<String, Object?>?> _localJson(
    SyncableTable<dynamic> tableConfig,
    String id,
  ) async {
    final idColumn = tableConfig.entityIdColumn;
    if (idColumn == null) return null;
    final table = tableConfig.table;
    final rows = await _db
        .customSelect(
          'SELECT * FROM ${quoteSqlIdentifier(table.actualTableName)} '
          'WHERE ${quoteSqlIdentifier(idColumn.name)} = ? LIMIT 1',
          variables: [Variable.withString(id)],
          readsFrom: {table},
        )
        .get();
    if (rows.isEmpty) return null;
    final Object? mapped = table.map(rows.single.data);
    final entity = mapped is Future ? await mapped : mapped;
    // Called dynamically: read through `SyncableTable<dynamic>`, the field of
    // a `SyncableTable<Todo>` is a `(Todo) => …`, which is no
    // `(dynamic) => …`. The argument is still checked.
    // ignore: avoid_dynamic_calls
    return ((tableConfig as dynamic).toJson(entity) as Map)
        .cast<String, Object?>();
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
        'match the entity id against.',
      );
    }
    await _db.customUpdate(
      'DELETE FROM ${quoteSqlIdentifier(table.actualTableName)} '
      'WHERE ${quoteSqlIdentifier(idColumn.name)} = ?',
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
    kind,
    'Dropped the stuck operations of "$kind" $id, but its row could not be '
    'restored from the server',
    error,
    stackTrace,
  );

  /// A failure this engine raised itself already says what happened and what
  /// to do, so it reaches the app as it is. Anything else — an app's
  /// `fromJson`, the database — is wrapped in a [ParseException] that says
  /// which row it belongs to, since the bare error rarely names one.
  void _reportRow(
    String kind,
    String what,
    Object error,
    StackTrace stackTrace,
  ) {
    _events.emit(
      SyncErrorEvent.of(
        SyncPhase.push,
        error is SyncException
            ? error
            : ParseException('$what: $error', error, stackTrace),
        stackTrace: stackTrace,
        kind: kind,
      ),
    );
  }
}
