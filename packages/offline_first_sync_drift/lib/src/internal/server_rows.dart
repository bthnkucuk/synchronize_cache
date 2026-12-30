import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/internal/json_depth.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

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
) {
  if (nestsDeeperThan(row, maxRowDepth)) {
    return 'it nests deeper than $maxRowDepth levels';
  }
  if (table == null || id.isEmpty) return null;
  final String answered;
  try {
    answered = table.idOf(table.fromJson(row));
  } on Object {
    return null;
  }
  return answered == id ? null : 'it is the record ${jsonEncode(answered)}';
}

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
