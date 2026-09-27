import 'package:docs_example/database/database.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How notes are synced — the same shape as `todoSyncTable`: registering a
/// second kind with the engine is exactly this much work.
SyncableTable<Note> noteSyncTable(AppDatabase db) => SyncableTable<Note>(
  kind: 'notes',
  table: db.notes,
  fromJson: Note.fromJson,
  toJson: (note) => note.toJson(),
  toInsertable: (note) => note.toInsertable(),
  getId: (note) => note.id,
  getUpdatedAt: (note) => note.updatedAt,
);
