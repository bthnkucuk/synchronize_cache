import 'package:docs_example/database/database.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How todos are synced: the kind the backend serves them as (`/todos`), the
/// table they are stored in, and how a row travels. The one place that says
/// it — the engine and the repository are handed the same table.
SyncableTable<Todo> todoSyncTable(AppDatabase db) => SyncableTable<Todo>(
  kind: 'todos',
  table: db.todos,
  fromJson: Todo.fromJson,
  toJson: (todo) => todo.toJson(),
  toInsertable: (todo) => todo.toInsertable(),
  getId: (todo) => todo.id,
  getUpdatedAt: (todo) => todo.updatedAt,
);
