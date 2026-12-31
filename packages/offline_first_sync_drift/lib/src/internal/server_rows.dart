import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/internal/json_depth.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

/// Outcome of validating and (optionally) parsing a canonical server row for
/// `(table, id)` in a single `table.fromJson` pass.
@internal
final class const ParsedServerRow({
  /// Non-null when the row cannot be taken for `(table, id)` (too deeply nested
  /// or belongs to another entity id).
  final String? unusable,

  /// Parsed insertable ready for local DB write-back when [table] is non-null,
  /// [unusable] is null, and parsing succeeded.
  final Insertable<dynamic>? insertable,

  /// Parse or insertable-conversion error when the row passed usability checks
  /// but `table.fromJson` or `table.serverRow` threw.
  final (Object, StackTrace)? parseError,
});

/// Validates [row] for `(table, id)` and — when [buildInsertable] is true —
/// builds its [Insertable] in the same single `table.fromJson` call.
@internal
ParsedServerRow parseServerRow(
  SyncableTable<dynamic>? table,
  String id,
  Map<String, Object?> row, {
  bool buildInsertable = true,
}) {
  if (nestsDeeperThan(row, maxRowDepth)) {
    return const ParsedServerRow(
      unusable: 'it nests deeper than $maxRowDepth levels',
    );
  }
  if (table == null) return const ParsedServerRow();
  if (!buildInsertable && id.isEmpty) return const ParsedServerRow();

  final Object? entity;
  try {
    entity = table.fromJson(row);
  } on Object catch (e, st) {
    return ParsedServerRow(parseError: (e, st));
  }

  if (id.isNotEmpty) {
    String? answered;
    try {
      answered = table.idOfWithJson(entity, row);
    } on Object {
      // Cannot prove it is another record; continue to buildInsertable if asked.
    }
    if (answered != null && answered != id) {
      return ParsedServerRow(
        unusable: 'it is the record ${jsonEncode(answered)}',
      );
    }
  }

  if (!buildInsertable) return const ParsedServerRow();
  try {
    return ParsedServerRow(insertable: table.serverRow(entity));
  } on Object catch (e, st) {
    return ParsedServerRow(parseError: (e, st));
  }
}

/// Why [row], a record the server answered a write of the entity [id] of
/// [table]'s kind with, cannot be taken for that entity's row — null when
/// it can.
///
/// * It nests deeper than [maxRowDepth]: written back, encoded into the
///   operations queued behind the write or into a conflict's mark, it ran
///   out of stack and failed the push's transaction — at every sync, for as
///   long as the server answered so.
/// * It is another record: [table] reads an id from it that is not [id].
///   It used to be written over that other row — and a conflict was
///   settled against it, the edits queued behind the write re-based onto
///   it: a server that answers with the wrong record (a bug, a cache that
///   mixed two answers up, a hostile one) changed a row nobody pushed, and
///   a merge forced onto the right one lost the server's newer version.
///
/// A write without an id ([id] empty) — a creation the server names — is
/// not checked for the id, and neither is a record [table] cannot read:
/// writing it back says so.
@internal
String? whyNotTheRow(
  SyncableTable<dynamic>? table,
  String id,
  Map<String, Object?> row,
) => parseServerRow(table, id, row, buildInsertable: false).unusable;

/// Lays [changedFields] from [local] over [serverRow]: present fields take
/// [local]'s value, while fields in [changedFields] omitted from [local]
/// (e.g. `toJson` with `includeIfNull: false` after clearing a field) are
/// removed rather than keeping the server's stale value.
@internal
Map<String, Object?> overlayChangedFields(
  Map<String, Object?> serverRow,
  Map<String, Object?> local,
  Iterable<String> changedFields,
) {
  final merged = Map<String, Object?>.from(serverRow);
  for (final field in changedFields) {
    if (local.containsKey(field)) {
      merged[field] = local[field];
    } else {
      merged.remove(field);
    }
  }
  return merged;
}

/// Upserts [items] into [table] in one Drift batch, falling back to per-row
/// upserts on batch failure so a single bad row does not abort the rest.
///
/// If [shouldFallback] returns `false` for a batch or per-row error, that error
/// is rethrown immediately (e.g. `SQLITE_FULL` rolls back the transaction).
/// Otherwise [onRowError] records each failing item's error.
@internal
Future<void> batchUpsertWithFallback<T>(
  GeneratedDatabase db,
  TableInfo<Table, dynamic> table,
  List<T> items, {
  required Insertable<dynamic> Function(T item) insertableOf,
  required void Function(T item, Object error, StackTrace stackTrace)
  onRowError,
  bool Function(Object error)? shouldFallback,
}) async {
  if (items.isEmpty) return;
  try {
    await db.batch(
      (b) => b.insertAllOnConflictUpdate(table, [
        for (final item in items) insertableOf(item),
      ]),
    );
  } on Object catch (e, st) {
    if (shouldFallback != null && !shouldFallback(e)) rethrow;
    if (items.length == 1) {
      onRowError(items.single, e, st);
      return;
    }
    for (final item in items) {
      try {
        await db.into(table).insertOnConflictUpdate(insertableOf(item));
      } on Object catch (rowError, rowSt) {
        if (shouldFallback != null && !shouldFallback(rowError)) rethrow;
        onRowError(item, rowError, rowSt);
      }
    }
  }
}
