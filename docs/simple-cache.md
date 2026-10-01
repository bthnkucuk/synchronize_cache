---
sidebar_position: 4
---
# Simple Cache

A guide to the basic offline-first scenario: local data storage with automatic server synchronization.

## When to Use

Simple cache is suitable for applications where:

- Data is read much more frequently than written (read-heavy)
- The application is primarily used on a single device
- Conflicts are rare or a "server wins" strategy is acceptable
- Instant UI responsiveness without waiting for the network is required

| Criterion | Simple Cache | Advanced Cache |
|---|---|---|
| Conflict resolution | `serverWins` / `autoPreserve` | `merge` / `manual` / `lastWriteWins` |
| Multi-device support | Single device | Multiple devices |
| Field tracking | Not needed | `changedFields` for field-level merge |
| Integration complexity | Minimal | Moderate |

## How It Works

The library uses the **Outbox pattern**:

1. **Reading** — always from the local Drift database. Instant response, works offline.
2. **Writing** — the row is saved to the local DB and the operation is placed in a queue (the outbox), both in one transaction.
3. **Push** — when `engine.sync()` is called, the operations in the outbox are sent to the server.
4. **Pull** — after push, the engine downloads new data from the server (cursor-based pagination) and applies it to the local DB. A row with operations queued keeps this device's version: a pull does not write over it ([What a Row Shows](./sync-engine.md#what-a-row-shows)).

```
UI  -->  Drift DB  -->  Outbox  -->  sync()  -->  Server
         (read)        (write)      (push+pull)
```

## Project Setup

### 1. Dependencies

```yaml
dependencies:
  drift: ^2.35.0
  drift_flutter: ^0.3.1
  json_annotation: ^4.12.0
  offline_first_sync_drift: ^0.3.0
  offline_first_sync_drift_rest: ^0.2.2
  # uuid: ^4.5.1 # optional: ids are made on the device, by this or any generator

dev_dependencies:
  build_runner: ^2.16.1
  drift_dev: ^2.35.0
  json_serializable: ^6.14.1
```

### 2. build.yaml

Drift's code generation needs two options here — both required, not a matter of style:

```yaml
# build.yaml, next to pubspec.yaml
targets:
  $default:
    builders:
      drift_dev:
        enabled: false
      drift_dev:analyzer:
        enabled: true
        options: &options
          store_date_time_values_as_text: true
      drift_dev:modular:
        enabled: true
        options: *options
```

- **Modular generation** (`drift_dev:modular`): the sync tables come from the package through `include`, and modular generation uses the package's generated code for them instead of generating a second copy into your app.
- **`store_date_time_values_as_text: true`**: by default drift stores a `DateTime` as unix **seconds**, which cuts the milliseconds off the server's `updated_at`. The app then sends that shortened value back as the version of every edit, it never equals the server's, and each edit is rejected as a conflict.

### 3. Data Model

Create a model with JSON serialization:

```dart
// lib/models/todo.dart
import 'package:drift/drift.dart' show Value;
import 'package:json_annotation/json_annotation.dart';

part 'todo.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Todo {
  Todo({
    required this.id,
    required this.title,
    this.description,
    this.completed = false,
    this.priority = 3,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  final String id;
  final String title;
  final String? description;
  final bool completed;
  final int priority;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;

  factory Todo.fromJson(Map<String, dynamic> json) => _$TodoFromJson(json);
  Map<String, dynamic> toJson() => _$TodoToJson(this);

  /// A nullable field takes a [Value], as in drift's own companions:
  /// `description: const Value(null)` clears it, leaving it out keeps it.
  /// With a plain `String?`, `null` would have to mean "keep", and no copy
  /// could ever clear the field.
  Todo copyWith({
    String? title,
    Value<String?> description = const Value.absent(),
    bool? completed,
    int? priority,
    DateTime? updatedAt,
    Value<DateTime?> deletedAt = const Value.absent(),
    Value<DateTime?> deletedAtLocal = const Value.absent(),
  }) {
    return Todo(
      id: id,
      title: title ?? this.title,
      description: description.present ? description.value : this.description,
      completed: completed ?? this.completed,
      priority: priority ?? this.priority,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
      deletedAtLocal:
          deletedAtLocal.present ? deletedAtLocal.value : this.deletedAtLocal,
    );
  }
}
```

### 4. Drift Table

The table must use the `SyncColumns` mixin to add system fields (`updatedAt`, `deletedAt`, `deletedAtLocal`):

```dart
// lib/database/tables/todos.dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../models/todo.dart';

@UseRowClass(Todo, generateInsertable: true)
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text().withLength(min: 1, max: 255)();
  TextColumn get description => text().nullable()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  IntColumn get priority => integer().withDefault(const Constant(3))();

  @override
  Set<Column> get primaryKey => {id};
}
```

Why these three columns:

- **`updatedAt`** — the row's version, set by the server. The engine sends it back with every edit to detect conflicts, and pulls page through the rows by it.
- **`deletedAt`** — a delete on the server. Rows are not removed, only marked, so that the delete reaches every device as a row it pulls (a tombstone).
- **`deletedAtLocal`** — a delete on this device that the server has not heard of yet. It hides the row until the delete is synced.

`generateInsertable: true` generates `todo.toInsertable()`, which the engine writes rows with.

### 5. Database

The DB class includes sync tables via `include` and applies `SyncDatabaseMixin`:

```dart
// lib/database/database.dart
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'database.drift.dart';
import 'tables/todos.dart';

// Modular generation puts `toInsertable()` next to the table: re-exported,
// `import 'database.dart'` is the one import the rest of the app needs.
export '../models/todo.dart';
export 'tables/todos.drift.dart';

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [Todos],
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase([QueryExecutor? executor])
      : super(executor ?? _openConnection());

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'app',
      // In a browser the database runs on SQLite compiled to WebAssembly:
      // put sqlite3.wasm and drift_worker.js into web/ (drift's web docs
      // link both).
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
      );
}
```

> Open one database per user. The outbox and the pull cursors belong to the database and know no user: with one database for everyone, a change queued by one user would be pushed with the next one's credentials, and the next one's pull would start from the first one's cursors. Name the database after the user (`'app_$userId'` rather than `'app'`; the demo opens one per device and user) and close it at sign-out. `await db.claimSyncOwner(userId)` right after opening checks it: the database is claimed for the first user that opens it, and a claim for anybody else throws a `DatabaseOwnerException`; `SyncEngine(owner: userId)` checks the same before it sends anything. See [Users](./sync-engine.md#users).

> `SyncDatabaseMixin` provides the methods `enqueue()`, `takeOutbox()`, `ackOutbox()`, and cursor management. The `include` brings three tables: the outbox (`sync_outbox`), its per-operation metadata (`sync_outbox_meta`) and the pull cursors (`sync_cursors`). Adding sync to an app that already has users needs a migration that creates them — see [Migration Structure](./migration.md#5-migration-structure-and-schemaversion).

Then run `dart run build_runner build`; it writes `database.drift.dart`, `tables/todos.drift.dart` and `models/todo.g.dart`.

## SyncEngine Configuration

Register the table once — its kind on the server, its JSON both ways, and where a row keeps its id and version — and create the engine:

```dart
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

final todoSync = database.todos.syncTable(
  kind: 'todos',
  fromJson: Todo.fromJson,
  toJson: (t) => t.toJson(),
  toInsertable: (t) => t.toInsertable(),
  getId: (t) => t.id,
  getUpdatedAt: (t) => t.updatedAt,
);

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'your-auth-token',
);

final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: [todoSync],
  config: const SyncConfig(
    conflictStrategy: ConflictStrategy.serverWins,
    pageSize: 500,
    maxPushRetries: 5,
  ),
);
```

### SyncConfig Parameters for Simple Scenario

| Parameter | Value | Description |
|---|---|---|
| `conflictStrategy` | `ConflictStrategy.serverWins` | Server version wins on conflict |
| `pageSize` | `500` | Records per pull page |
| `maxOutboxTryCount` | `5` (default) | Failures an operation may have before it is stuck and no longer sent; only failures that are about the operation count |
| `pushOnEnqueue` | `false` (default) | `true` pushes a kind right after each write, debounced by `enqueuePushDebounce` |
| `fullResyncInterval` | `Duration(days: 7)` (default) | Full resync interval |

> For getting started, `ConflictStrategy.serverWins` is the simplest choice. If you want automatic merging without data loss, use `ConflictStrategy.autoPreserve` (the default value).

## CRUD Operations

### Reading

Reading is done from the local Drift DB — instant and network-free.

**Get a list (one-shot):**

```dart
Future<List<Todo>> getAll() {
  return (db.select(db.todos)
        ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
        ..orderBy([
          (t) => OrderingTerm(expression: t.priority),
          (t) => OrderingTerm(expression: t.title),
        ]))
      .get();
}
```

**Reactive stream (auto-updates on DB changes):**

```dart
Stream<List<Todo>> watchAll() {
  return (db.select(db.todos)
        ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
        ..orderBy([
          (t) => OrderingTerm(expression: t.priority),
          (t) => OrderingTerm(expression: t.title),
        ]))
      .watch();
}
```

**Get by ID:**

```dart
Future<Todo?> getById(String id) {
  return (db.select(db.todos)..where((t) => t.id.equals(id)))
      .getSingleOrNull();
}
```

### Writing

Every write goes through a `SyncWriter`: it writes the row and queues the operation for the server in **one transaction**, so the table and the outbox never disagree — a crash between the two cannot leave a change that is never sent, or an operation for a row that was not written.

```dart
final writer = db.syncWriter().forTable(todoSync);
```

A write of a row whose previous edit is still queued, and not yet taken by a push, is folded into that operation: three quick edits are one operation and one request, sent under the first one's `opId`. `db.syncWriter(coalesce: false)` keeps one operation per write.

### Creating

```dart
Future<Todo> create({required String title, String? description}) async {
  final now = DateTime.now().toUtc();
  // The id is made here, on the device: any generator works, and an empty id
  // is refused (StateError). For production apps, consider `package:uuid`.
  final id = 'todo-${now.microsecondsSinceEpoch}';

  final todo = Todo(
    id: id,
    title: title,
    description: description,
    updatedAt: now,
  );

  // A new record: no base version, so it cannot conflict.
  await writer.insertAndEnqueue(todo, localTimestamp: now);
  return todo;
}
```

### Updating

An update names the version it was made on, `baseUpdatedAt`: the `updatedAt` of the row as it was read. When the server has a newer version, the engine detects the conflict and resolves it with the configured strategy. While an earlier operation of the row is still queued, the new one takes that operation's base instead: the server has seen nothing newer of this device's.

```dart
Future<Todo> update(Todo todo, {String? title, bool? completed}) async {
  final now = DateTime.now().toUtc();

  final updated = todo.copyWith(
    title: title,
    completed: completed,
    updatedAt: now,
  );

  await writer.replaceAndEnqueueDiff(
    before: todo,
    after: updated,
    baseUpdatedAt: todo.updatedAt, // for conflict detection
    localTimestamp: now,
  );
  return updated;
}
```

`replaceAndEnqueueDiff` also works out which fields changed, by comparing the JSON of `before` and `after`, and queues them as the operation's `changedFields` — what `autoPreserve` merges by. Nothing to list by hand, so no field can be listed under its Dart name (`dueDate`) when the JSON calls it `due_date`. `writer.replaceAndEnqueue(updated, baseUpdatedAt: ...)` queues the whole row instead.

When `before` and `after` differ only in fields the diff leaves out (`id`, `updatedAt`, `deletedAtLocal` and the other system fields), the operation names no fields, which means every field: an `autoPreserve` merge then lays the whole local row over the server's. Skip the write when nothing changed.

### Deleting

Deletion is a soft delete: mark `deletedAtLocal` and queue a delete, again in one transaction.

```dart
Future<void> delete(Todo todo) async {
  final now = DateTime.now().toUtc();

  // `updatedAt` moves too: whatever is derived from this table notices a
  // row by its version. The base sent to the server stays the old one.
  final deleted = todo.copyWith(deletedAtLocal: Value(now), updatedAt: now);

  await writer.writeAndEnqueueDelete(
    localWrite: () async {
      await db.update(db.todos).replace(deleted.toInsertable());
    },
    id: todo.id,
    baseUpdatedAt: todo.updatedAt,
    localTimestamp: now,
  );
}
```

> When filtering lists, remember to exclude records with `deletedAt` or `deletedAtLocal`:
> ```dart
> ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
> ```

## Automatic Sync

### Periodic Sync

```dart
// Start auto-sync every 5 minutes
engine.startAuto(interval: const Duration(minutes: 5));

// Stop
engine.stopAuto();
```

### Sync on App Startup

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase();
  final engine = SyncEngine(/* ... */);

  // Sync on startup (non-blocking for UI)
  engine.sync().then<void>(
    (_) {},
    onError: (Object e) => debugPrint('Initial sync failed: $e'),
  );

  // Auto-sync
  engine.startAuto(interval: const Duration(minutes: 5));

  runApp(MyApp());
}
```

### Sync on Network Restore (Conceptual)

```dart
import 'package:connectivity_plus/connectivity_plus.dart';

Connectivity().onConnectivityChanged.listen((result) {
  if (result != ConnectivityResult.none) {
    engine.sync();
  }
});
```

### Manual Sync

```dart
// Full sync (push + pull)
final stats = await engine.sync();
print('Pushed: ${stats.pushed}, Pulled: ${stats.pulled}');

// The same, with what the run did per phase
final run = await engine.syncRun();
print('pushed=${run.push.pushed}, pulled=${run.pull.pulled}, '
    'stuck=${run.stuckOpsCount}');

// Full resync (reset cursors + pull all data)
final resynced = await engine.fullResync();
```

## Error Handling

### Event Subscription

`SyncEngine` provides an event stream for tracking status and errors:

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncStarted(:final phase):
      print('Sync started: $phase'); // push or pull
    case SyncProgress(:final done, :final total):
      print('Progress: $done/$total');
    case SyncCompleted(:final stats):
      print('Done: pushed=${stats?.pushed}, pulled=${stats?.pulled}');
    case SyncErrorEvent(:final error, :final phase):
      print('Error during $phase: $error');
    default:
      break;
  }
});
```

> `SyncEvent` is sealed: a `switch` without `default` must name every event type, and a type added in a later version becomes a compile error instead of a silent gap. The package's example (`example/example.dart` of `offline_first_sync_drift`) has such a switch over all of them.

### Exception Types

All exceptions inherit from `SyncException` and support pattern matching:

```dart
try {
  await engine.sync();
} on NetworkException catch (e) {
  // No network, timeout, server unavailable
  showSnackBar('No server connection');
} on TransportException catch (e) {
  // HTTP error (4xx, 5xx)
  showSnackBar('Server error: ${e.statusCode}');
} on SyncOperationException catch (e) {
  // General sync error
  showSnackBar('Sync error');
} on SyncException catch (e) {
  // Any other sync error
  showSnackBar('Something went wrong');
}
```

### SyncService Pattern for Flutter

Wrap `SyncEngine` in a service with `ChangeNotifier` for convenient UI integration:

```dart
class SyncService extends ChangeNotifier {
  SyncService({required AppDatabase db, required String baseUrl}) {
    _transport = RestTransport(
      base: Uri.parse(baseUrl),
      token: () async => '',
    );

    _engine = SyncEngine(
      db: db,
      transport: _transport,
      tables: [
        db.todos.syncTable(
          kind: 'todos',
          fromJson: Todo.fromJson,
          toJson: (t) => t.toJson(),
          toInsertable: (t) => t.toInsertable(),
          getId: (t) => t.id,
          getUpdatedAt: (t) => t.updatedAt,
        ),
      ],
      config: const SyncConfig(
        conflictStrategy: ConflictStrategy.serverWins,
        pageSize: 500,
        maxPushRetries: 5,
      ),
    );

    _subscription = _engine.events.listen(_handleEvent);
  }

  late final RestTransport _transport;
  late final SyncEngine<AppDatabase> _engine;
  late final StreamSubscription<SyncEvent> _subscription;

  SyncStatus _status = SyncStatus.idle;
  SyncStatus get status => _status;

  String? _error;
  String? get error => _error;

  bool get isSyncing => _status == SyncStatus.syncing;

  Future<SyncStats> sync() async {
    _status = SyncStatus.syncing;
    _error = null;
    notifyListeners();

    try {
      final stats = await _engine.sync();
      _status = SyncStatus.idle;
      notifyListeners();
      return stats;
    } catch (e) {
      _error = e.toString();
      _status = SyncStatus.error;
      notifyListeners();
      rethrow;
    }
  }

  void startAuto({Duration interval = const Duration(minutes: 5)}) {
    _engine.startAuto(interval: interval);
  }

  void stopAuto() {
    _engine.stopAuto();
  }

  void _handleEvent(SyncEvent event) {
    switch (event) {
      case SyncStarted():
        _status = SyncStatus.syncing;
        notifyListeners();
      case SyncCompleted():
        _status = SyncStatus.idle;
        notifyListeners();
      case SyncErrorEvent(:final error):
        _error = error.toString();
        _status = SyncStatus.error;
        notifyListeners();
      default:
        break;
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    _engine.dispose();
    _transport.close();
    super.dispose();
  }
}

enum SyncStatus { idle, syncing, error }
```

## A Complete App

- **Without a server:** the package's example, [`example/example.dart`](../packages/offline_first_sync_drift/example/example.dart), runs the whole cycle on this page — a table with the sync columns, writes through `SyncWriter`, a sync, a conflict, a delete — against a server kept in memory: `dart run example/example.dart` in `packages/offline_first_sync_drift`.
- **A Flutter app:** the demo of [`example/docs_example`](../example/docs_example/) is the repository's showcase: this page's table, database and repository, plus conflict dialogs, notes and a sync log, on mobile, desktop and the web, against the Dart Frog backend in [`example/backend`](../example/backend/). Five files hold what this page describes:

  | File | What it shows |
  |---|---|
  | [`lib/database/tables/todos.dart`](../example/docs_example/lib/database/tables/todos.dart) | The table with `SyncColumns` |
  | [`lib/database/database.dart`](../example/docs_example/lib/database/database.dart) | The database, `include` and `SyncDatabaseMixin`, the web options |
  | [`lib/features/todos/model/todo.dart`](../example/docs_example/lib/features/todos/model/todo.dart) | The model, its JSON and a `copyWith` that can clear a field |
  | [`lib/features/todos/data/todo_repository.dart`](../example/docs_example/lib/features/todos/data/todo_repository.dart) | Reads, and writes through `SyncWriter` |
  | [`lib/features/todos/data/todo_sync.dart`](../example/docs_example/lib/features/todos/data/todo_sync.dart) | The table's registration for sync |

  Its [README](../example/docs_example/README.md) says how to start the backend and the app; the backend's [README](../example/backend/README.md) has its routes, its users and the `/simulate/*` hooks the lab arms.

## Summary

A minimal offline-first Flutter app consists of:

1. **`build.yaml`** with modular generation and `store_date_time_values_as_text: true`
2. **Model** with the system fields (`updatedAt`, `deletedAt`, `deletedAtLocal`)
3. **Drift table** with the `SyncColumns` mixin
4. **Database** with the sync tables' `include` and `SyncDatabaseMixin`
5. **Repository** — reads from the table, writes through `SyncWriter`
6. **`SyncEngine`** with the table's registration and a transport (`RestTransport`)
7. **UI** reading with `watch()` streams, so a pulled change shows up by itself

## What's Next

- **[Advanced Cache](./advanced-cache.md)** — field-level merge, manual conflict resolution, multi-device sync
- **[Backend & Transport](./backend-transport.md)** — server-side implementation and `TransportAdapter` configuration
