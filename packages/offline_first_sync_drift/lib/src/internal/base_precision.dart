import 'dart:async';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/op.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

/// Restores sub-millisecond digits of operation bases that lost them.
///
/// An op's base is the version the app edited, exactly as the app passed
/// it. It is NOT replaced by the local row's `updated_at`: that column
/// belongs to the app (many bump it on every edit, which used to turn each
/// edit into a conflict), and a pull may have stored another client's write
/// there — using it would push over that write without the conflict the
/// server must report.
///
/// The one thing the local row is good for: ops enqueued before the outbox
/// stored microseconds carry a millisecond base. When the row still holds
/// that same version, its full-precision value is what the server has.
@immutable
final class const BasePrecisionRecovery(
  final GeneratedDatabase _db,
  final Map<String, SyncableTable<dynamic>> _tables,
) {
  /// False on the web, where `DateTime` stops at milliseconds: the local row
  /// cannot hold more digits than the op, so there is nothing to read.
  static final bool _keepsMicroseconds =
      DateTime.fromMicrosecondsSinceEpoch(1, isUtc: true).microsecond == 1;

  /// [ops] in the same order, each base restored where its local row allows.
  ///
  /// Only ops whose base may have lost digits — one on a whole millisecond,
  /// of a registered kind — have their row read, with one SELECT per kind
  /// and [maxSqlVariables] ids. It used to be one per op: 100 round trips
  /// for a batch of 100 such ops.
  FutureOr<List<Op>> withPreciseBases(List<Op> ops) {
    if (!_keepsMicroseconds) return ops;

    final idsByKind = <String, Set<String>>{};
    for (final op in ops) {
      final base = op.baseUpdatedAt;
      if (base == null || base.microsecond != 0) continue;
      if (!_tables.containsKey(op.kind)) continue;
      (idsByKind[op.kind] ??= {}).add(op.id);
    }
    if (idsByKind.isEmpty) return ops;

    return _recover(ops, idsByKind);
  }

  Future<List<Op>> _recover(
    List<Op> ops,
    Map<String, Set<String>> idsByKind,
  ) async {
    final localVersions = {
      for (final MapEntry(key: kind, value: ids) in idsByKind.entries)
        kind: await _readLocalVersions(_tables[kind]!, ids.toList()),
    };
    return [
      for (final op in ops) _recovered(op, localVersions[op.kind]?[op.id]),
    ];
  }

  /// [op] with [local], the version its row holds, as its base — when the
  /// base is that version cut to milliseconds.
  Op _recovered(Op op, DateTime? local) {
    final base = op.baseUpdatedAt;
    if (base == null || base.microsecond != 0) return op;
    if (local == null || local.microsecond == 0) return op;
    if (local.millisecondsSinceEpoch != base.millisecondsSinceEpoch) return op;

    return switch (op) {
      UpsertOp() => op.copyWith(baseUpdatedAt: local),
      DeleteOp() => DeleteOp(
        opId: op.opId,
        kind: op.kind,
        id: op.id,
        localTimestamp: op.localTimestamp,
        baseUpdatedAt: local,
      ),
    };
  }

  /// The local `updated_at` of the rows of [ids], keyed on the column that
  /// holds the entity id ([SyncableTable.entityIdColumn]).
  ///
  /// Leaves out what it cannot tell — a table without such a column, a row
  /// that is absent, one without a readable timestamp: those ops keep their
  /// base rather than a guessed one.
  Future<Map<String, DateTime>> _readLocalVersions(
    SyncableTable<dynamic> tableConfig,
    List<String> ids,
  ) async {
    final idColumn = tableConfig.entityIdColumn;
    if (idColumn == null) return const {};

    final table = tableConfig.table;
    final quotedTable = quoteSqlIdentifier(table.actualTableName);
    final quotedId = quoteSqlIdentifier(idColumn.name);
    final updatedAtColumn = !tableConfig.hasCustomUpdatedAt
        ? tableConfig.updatedAtColumn
        : null;
    final versions = <String, DateTime>{};
    final seen = <String>{};

    if (updatedAtColumn != null) {
      final quotedUpdatedAt = quoteSqlIdentifier(updatedAtColumn.name);
      for (final chunk in ids.slices(maxSqlVariables)) {
        final placeholders = List.filled(chunk.length, '?').join(', ');
        final rows = await _db
            .customSelect(
              'SELECT $quotedId AS _id, $quotedUpdatedAt AS _ts '
              'FROM $quotedTable WHERE $quotedId IN ($placeholders)',
              variables: [for (final id in chunk) Variable.withString(id)],
              readsFrom: {table},
            )
            .get();

        for (final row in rows) {
          final id = '${row.data['_id']}';
          if (!seen.add(id)) continue;
          final ts = row.readNullable<DateTime>('_ts');
          if (ts != null) versions[id] = ts.toUtc();
        }
      }
      return versions;
    }

    for (final chunk in ids.slices(maxSqlVariables)) {
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await _db
          .customSelect(
            'SELECT * FROM $quotedTable '
            'WHERE $quotedId IN ($placeholders)',
            variables: [for (final id in chunk) Variable.withString(id)],
            readsFrom: {table},
          )
          .get();

      for (final row in rows) {
        // A table keyed on more than one column can hold several rows with
        // one entity id (one per account); the first counts, as it did when
        // each row was looked up on its own with `LIMIT 1`.
        final id = '${row.data[idColumn.name]}';
        if (!seen.add(id)) continue;

        final Object? mapped = table.map(row.data);
        final entity = mapped is Future ? await mapped : mapped;
        try {
          versions[id] = tableConfig.updatedAtOf(entity).toUtc();
        } catch (_) {
          // SyncableTable.updatedAtOf throws StateError if it can't find a
          // timestamp; defensively leave the op's base alone.
        }
      }
    }
    return versions;
  }
}
