import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/event_emitter.dart';
import 'package:offline_first_sync_drift/src/internal/own_kinds.dart';
import 'package:offline_first_sync_drift/src/internal/server_rows.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/internal/timestamp_codec.dart';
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
final class StuckOperationsService<DB extends SyncDatabaseMixin> {
  const StuckOperationsService({
    required this._db,
    required this._outbox,
    required this._transport,
    required this._tables,
    required this._ownKinds,
    required this._config,
    required this._events,
  });

  final DB _db;
  final OutboxService _outbox;
  final TransportAdapter _transport;
  final Map<String, SyncableTable<dynamic>> _tables;
  final Set<String> _ownKinds;
  final SyncConfig _config;
  final StreamController<SyncEvent> _events;

  /// How many stuck rows [drop] reads at a time.
  static const _dropPageSize = 100;

  /// Operations that reached the stuck threshold, oldest first: all of them,
  /// or with [limit] the oldest [limit].
  ///
  /// Here and in [retry] and [drop], only the kinds this service owns
  /// (table-backed and outbox-only) — the ones in [kinds] when given, and
  /// naming another is an [ArgumentError]: another engine's stuck operations
  /// on the same database are that engine's to show, retry or drop.
  Future<List<Op>> getStuck({Set<String>? kinds, int? limit}) async =>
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
    // stuck ops and metadata in one transaction instead of 3N queries.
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
      final page = await _stuckRows(kinds: tableBacked, after: after);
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
    final stuck = await _stuckOf(kind, id);
    // Retried or dropped since its page was read: nothing left to do.
    if (stuck.opIds.isEmpty) return;
    await _discard(kind, id, stuck);
  }

  /// The stuck operations of `(kind, [id])`, oldest first, and the base of
  /// the oldest of them that has one: the last version of the row this
  /// device had from the server when they were queued.
  Future<({List<String> opIds, DateTime? base})> _stuckOf(
    String kind,
    String id,
  ) async {
    final rows = await _db
        .customSelect(
          'SELECT ${TableColumns.opId}, ${TableColumns.baseUpdatedAt} '
          'FROM ${TableNames.syncOutbox} '
          'WHERE ${TableColumns.kind} = ? AND ${TableColumns.entityId} = ? '
          'AND ${TableColumns.tryCount} >= ? '
          'ORDER BY +${TableColumns.ts}, rowid',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(_config.maxOutboxTryCount),
          ],
        )
        .get();
    final base = rows
        .map((row) => row.readNullable<int>(TableColumns.baseUpdatedAt))
        .nonNulls
        .firstOrNull;
    return (
      opIds: [for (final row in rows) row.read<String>(TableColumns.opId)],
      base: base == null ? null : decodeTimestamp(base),
    );
  }

  /// The operations of `(kind, id)` queued that are not stuck — newer edits
  /// of the row, still on their way — read once with all columns needed by
  /// [_handOver] so no extra `sync_outbox` round-trips run inside the
  /// transaction.
  Future<
    List<
      ({
        String opId,
        bool isDelete,
        String? payload,
        Set<String>? changedFields,
        bool hasBase,
      })
    >
  >
  _laterOps(String kind, String id) async {
    final rows = await _db
        .customSelect(
          'SELECT ${TableColumns.opId}, ${TableColumns.op}, '
          '${TableColumns.payload}, ${TableColumns.changedFields}, '
          '${TableColumns.baseUpdatedAt} '
          'FROM ${TableNames.syncOutbox} '
          'WHERE ${TableColumns.kind} = ? AND ${TableColumns.entityId} = ? '
          'AND ${TableColumns.tryCount} < ?',
          variables: [
            Variable.withString(kind),
            Variable.withString(id),
            Variable.withInt(_config.maxOutboxTryCount),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          opId: row.read<String>(TableColumns.opId),
          isDelete: row.read<String>(TableColumns.op) == OpType.delete,
          payload: row.readNullable<String>(TableColumns.payload),
          changedFields: switch (row.readNullable<String>(
            TableColumns.changedFields,
          )) {
            final text? =>
              (jsonDecode(text) as List<Object?>).cast<String>().toSet(),
            null => null,
          },
          hasBase: row.readNullable<int>(TableColumns.baseUpdatedAt) != null,
        ),
    ];
  }

  /// Drops the stuck operations of `(kind, id)` and takes their effect out
  /// of the row: it becomes what the server has — or, when newer operations
  /// of the row are queued, those take over (see [_handOver]). Leaves
  /// everything alone when the server could not be asked.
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

    await _db.transaction(() async {
      await _outbox.ack(stuck.opIds);
      // Read here: an edit made while the server was being asked counts.
      final later = await _laterOps(kind, id);
      if (later.isNotEmpty) {
        if (serverJson != null) {
          await _handOver(tableConfig, id, stuck.base, later, serverJson);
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
          _reportUnremovedRow(kind, id, e, st);
        }
      }
    });
  }

  /// The newer operations of a row whose stuck ones were just dropped take
  /// over from them, the way operations queued behind a pushed one do:
  ///
  /// * based on [base], the version the dropped ones were based on — the
  ///   last one this device had from the server, and theirs already unless
  ///   an older version of this package queued them with the app's own
  ///   write time. They used to go out on that, and meet a `409` from this
  ///   device itself (QA F25). Another device's write since then is still a
  ///   conflict when they are pushed: a real one.
  /// * carrying [serverJson], the server's row, with their own
  ///   `changedFields` laid over it: an upsert holds the whole row as the app
  ///   had it, the dropped edit included, and sent as it was it would put
  ///   that edit on the server after all. One that names no fields is left
  ///   as it is.
  /// * the local row becomes the server's with their fields — the dropped
  ///   edit taken out of it — when every one of them is an upsert that names
  ///   its fields; otherwise it is left to them as it is.
  Future<void> _handOver(
    SyncableTable<dynamic> tableConfig,
    String id,
    DateTime? base,
    List<
      ({
        String opId,
        bool isDelete,
        String? payload,
        Set<String>? changedFields,
        bool hasBase,
      })
    >
    later,
    Map<String, Object?> serverJson,
  ) async {
    final kind = tableConfig.kind;
    final encodedBase = base == null ? null : encodeTimestamp(base);
    final updates = <(String opId, int? baseUpdatedAt, String? payload)>[];
    for (final op in later) {
      final newBase = encodedBase != null && op.hasBase ? encodedBase : null;
      String? newPayload;
      if (!op.isDelete && op.payload != null && op.changedFields != null) {
        final decoded = jsonDecode(op.payload!) as Map<String, Object?>;
        newPayload = jsonEncode(
          overlayChangedFields(serverJson, decoded, op.changedFields!),
        );
      }
      if (newBase != null || newPayload != null) {
        updates.add((op.opId, newBase, newPayload));
      }
    }
    if (updates.isNotEmpty) {
      await _db.updateOutboxOpFields(updates);
    }
    if (later.any((op) => op.isDelete || op.changedFields == null)) return;
    final theirs = {for (final op in later) ...?op.changedFields};
    try {
      final local = await _localJson(tableConfig, id);
      if (local == null) return;
      final row = overlayChangedFields(serverJson, local, theirs);
      await _db
          .into(tableConfig.table)
          .insertOnConflictUpdate(
            tableConfig.serverRow(tableConfig.fromJson(row)),
          );
    } on Object catch (e, st) {
      _reportUnrestoredRow(kind, id, e, st);
    }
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
        'match the entity id against. The row stays as it is; give the table '
        'a column named "${SyncFields.id}" holding the entity id, or a '
        'single-column primary key.',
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

  /// The same the other way round: the server does not have the row, so the
  /// local one had to go, and it could not.
  void _reportUnremovedRow(
    String kind,
    String id,
    Object error,
    StackTrace stackTrace,
  ) => _reportRow(
    kind,
    'Dropped the stuck operations of "$kind" $id, but its row could not be '
    'removed although the server does not have it',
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
