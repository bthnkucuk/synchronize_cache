import 'package:docs_example/database/database.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// Writes a user's edit laid over a row as it is at the moment the edit is
/// written, and queues it — with the writer's transaction the only one.
///
/// The obvious shape is one transaction around the whole edit: read the row,
/// lay the edit over it, `replaceAndEnqueue`. But the writer tells the engine
/// that something was queued (`SyncDatabaseMixin.onOutboxCommitted`) as soon
/// as *its* transaction ends — then a nested one, still inside the caller's.
/// "Send right after every change" (`SyncConfig.pushOnEnqueue`) starts its
/// 250 ms timer right there, in the zone of that enclosing transaction, and
/// the push it starts reads the database through it once it has long been
/// committed: it fails before it sends anything, and nothing says so. A tick
/// in the todo list stayed queued with "attempts 0 of 5" (QA 2026-09-28 #1).
/// That is offline_first_sync_drift's to fix — the hook should fire after the
/// outermost commit, and its timer should not take the caller's zone along;
/// until it does, an edit is written this way.
///
/// The row is read, the edit laid over it, and the result written and queued
/// by `SyncEntityWriter.writeAndEnqueueOp`, which reads the row once more
/// inside its transaction: when it is no longer the row the edit was laid
/// over — a pull stored the server's version, another window of the app
/// saved — the write is rolled back and the edit laid over the new row. The
/// outcome is the one transaction's: the edit wins its fields, and nothing
/// else of the row is written back as it was.
final class EditWriter<T> {
  new(this._db, this._table)
    : _writer = SyncWriter<AppDatabase>(_db).forTable(_table);

  final AppDatabase _db;
  final SyncableTable<T> _table;
  final SyncEntityWriter<T, AppDatabase> _writer;

  /// How many times an edit is laid over a row that keeps changing under it
  /// before it gives up.
  static const _attempts = 5;

  /// Lays [edit] over the row [read] returns and writes the result, queued
  /// as an upsert of [changedFields] based on the version it was laid over.
  ///
  /// [read] returns the row as it is, or throws when it cannot be edited —
  /// deleted meanwhile; it is asked again inside the write, and what it
  /// throws there rolls the write back. [edit] gets the row and the time of
  /// the edit, and returns the row to write. With no [changedFields] nothing
  /// is written, and the row as it is is returned.
  Future<T> write({
    required Future<T> Function() read,
    required Set<String> changedFields,
    required T Function(T current, DateTime now) edit,
  }) async {
    for (var attempt = 1; ; attempt++) {
      final current = await read();
      if (changedFields.isEmpty) return current;

      final now = DateTime.now().toUtc();
      final updated = edit(current, now);
      final currentJson = _table.toJson(current);
      try {
        await _writer.writeAndEnqueueOp(
          localWrite: () async {
            if (await read() != current) throw const _RowMoved();
            await _db
                .update(_table.table)
                .replace(_table.getInsertable(updated));
          },
          op: UpsertOp.create(
            kind: _table.kind,
            id: _table.idOf(updated),
            payloadJson: _table.toJson(updated),
            // The row the edit was laid over.
            baseUpdatedAt: tryParseServerTimestamp(
              currentJson[SyncFields.updatedAtSnake] ??
                  currentJson[SyncFields.updatedAt],
            ),
            changedFields: changedFields,
            localTimestamp: now,
          ),
        );
        return updated;
      } on _RowMoved {
        if (attempt == _attempts) {
          throw StateError(
            '${_table.kind}/${_table.idOf(current)} kept changing while it '
            'was edited',
          );
        }
      }
    }
  }
}

/// The row changed between the read an edit was laid over and its write.
final class _RowMoved implements Exception {
  const new();
}
