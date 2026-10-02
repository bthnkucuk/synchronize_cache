---
sidebar_position: 1
---
# Quick Start

## Installation

```yaml
# pubspec.yaml
dependencies:
  drift: ^2.35.0
  offline_first_sync_drift: ^0.3.0
  offline_first_sync_drift_rest: ^0.2.2
  http: ^1.6.0

dev_dependencies:
  drift_dev: ^2.35.0
  build_runner: ^2.16.1
```

The sync tables come from this package and are shared with your database, so
drift has to generate code **modularly**. Add a `build.yaml` next to
`pubspec.yaml`:

```yaml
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

`store_date_time_values_as_text: true` is required, not optional: by default
drift stores a `DateTime` as whole seconds, the base version of every edit
loses its fraction, never equals the server's version again, and every edit is
rejected as a conflict. (An app whose database already exists needs a
migration to switch — see the main README.)

Run:

```bash
dart pub get
```

## Table Definition

Create a Drift table and apply the `SyncColumns` mixin, which adds the `updatedAt`, `deletedAt`, and `deletedAtLocal` fields:

```dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}
```

`SyncColumns` adds:
- `updatedAt` — `DateTimeColumn`, the server's version of the row (UTC)
- `deletedAt` — `DateTimeColumn?`, when the server deleted it (a tombstone a pull brought)
- `deletedAtLocal` — `DateTimeColumn?`, when it was deleted on this device

## Database Setup

Apply `SyncDatabaseMixin` and include the sync tables via `include`:

```dart
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'app_database.drift.dart';

@DriftDatabase(
  tables: [Todos],
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;
}
```

`include` adds the system tables `sync_outbox`, `sync_outbox_meta` and
`sync_cursors`. `SyncDatabaseMixin` provides the outbox and cursor methods
the engine uses. Adding sync to an app that already has users needs a
migration that creates them — see [Migration](./migration.md).

Generate code:

```bash
dart run build_runner build --delete-conflicting-outputs
```

## Registering Tables for Sync

`SyncableTable` binds a Drift table to server serialization:

```dart
final todoSync = db.todos.syncTable(
  kind: 'todos',
  fromJson: Todo.fromJson,
  toJson: (todo) => todo.toJson(),
  getId: (todo) => todo.id,
  getUpdatedAt: (todo) => todo.updatedAt,
);
```

A data class drift generates is an `Insertable` itself; with a row class of
your own (`@UseRowClass(Todo, generateInsertable: true)`) pass
`toInsertable: (todo) => todo.toInsertable()` as well.

`Todo.fromJson` and `todo.toJson()` here are the ones drift generates. Their
keys are the Dart field names (`updatedAt`, `deletedAt`, `deletedAtLocal`), and
`toJson()` writes a `DateTime` as milliseconds since the epoch. They cannot read
a server that sends `updated_at`, as the examples in
[Backend and Transport](./backend-transport.md) do: the record a write is
answered with then fails the kind's push on every sync, and every pulled row is
skipped with a `SyncErrorEvent`. Serve the keys drift uses; or let drift use the
SQL column names — `use_sql_column_name_as_json_key: true` in the options of
`build.yaml`, and
`driftRuntimeOptions.defaultSerializer = const ValueSerializer.defaults(serializeDateTimeValuesAsString: true);`
before the first sync, so that dates go out as ISO 8601; or write the row class
yourself (`@UseRowClass`).

`SyncableTable` parameters:

| Parameter | Type | Required | Description |
|---|---|---|---|
| `kind` | `String` | yes | Entity name on the server |
| `table` | `TableInfo<Table, T>` | yes | Drift table |
| `fromJson` | `T Function(Map<String, dynamic>)` | yes | Deserialization from server JSON |
| `toJson` | `Map<String, dynamic> Function(T)` | yes | Serialization to JSON for the server |
| `toInsertable` | `Insertable<T> Function(T)?` | no | Conversion to `Insertable` for DB writes |
| `getId` | `String Function(T)?` | no | Get entity ID (defaults to `id` field) |
| `getUpdatedAt` | `DateTime Function(T)?` | no | Get `updatedAt` (defaults to `updatedAt` field) |

`db.todos.syncTable(...)` requires `getId` and `getUpdatedAt`, so that no
field is looked up by name at run time.

## Creating a SyncEngine

```dart
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getAuthToken()}',
);

final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [todoSync],
);
```

### SyncEngine Parameters

| Parameter | Type | Default | Description |
|---|---|---|---|
| `db` | `DB extends SyncDatabaseMixin` | — | Database with `SyncDatabaseMixin` (one without it does not compile) |
| `transport` | `TransportAdapter` | — | Transport (e.g., `RestTransport`) |
| `tables` | `List<SyncableTable>` | — | List of tables to sync |
| `config` | `SyncConfig` | `SyncConfig()` | Sync configuration |
| `tableConflictConfigs` | `Map<String, TableConflictConfig>?` | `null` | Per-table conflict strategies |
| `owner` | `String?` | `null` | The user the database is synced for: an engine for anybody else is refused (`DatabaseOwnerException`) |

### RestTransport Parameters

| Parameter | Type | Default | Description |
|---|---|---|---|
| `base` | `Uri` | — | Base API URL |
| `token` | `Future<String> Function()` | — | Value of the `Authorization` header, asked at the start of every push, pull page, fetch and force push (the requests of one push share it), and again after a `401` when there is no `refreshToken` |
| `refreshToken` | `Future<String> Function()?` | `null` | Renews the credentials after a `401`; the request is sent once more with what it returns |
| `client` | `http.Client?` | `http.Client()` | HTTP client |
| `pushConcurrency` | `int` | `1` | Push request concurrency |
| `enableBatch` | `bool` | `false` | Enable batch API |
| `batchSize` | `int` | `100` | Max operations per batch request |
| `maxRetries` | `int` | `5` | Max retry count |
| `requestTimeout` | `Duration?` | 30 s | How long one attempt may send and receive nothing |

## Working with Data

### Reading

Use standard Drift queries:

```dart
// Everything that is not deleted, here or on the server
final todos = await (db.select(db.todos)
  ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull()))
  .get();

// Single record by ID
final todo = await (db.select(db.todos)
  ..where((t) => t.id.equals(todoId)))
  .getSingleOrNull();

// Reactive stream
final stream = (db.select(db.todos)
  ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull()))
  .watch();
```

### Writing: the row and its operation together

Every change is two writes — the row, and the operation in the outbox that
tells the server — and they belong in **one transaction**: written one after
the other, a crash in between leaves a change that is never sent. The typed
writer does both at once:

```dart
final writer = db.syncWriter().forTable(todoSync);
```

### Creating

```dart
final now = DateTime.now().toUtc();
// Any id generator works. For production apps, consider `package:uuid`.
final todoId = 'todo-${now.microsecondsSinceEpoch}';

await writer.insertAndEnqueue(
  Todo(id: todoId, title: 'Buy milk', completed: false, updatedAt: now),
);
```

The id is made here, on the device. The engine keys the row, its operations and
its version on it, and nothing would put an id the server assigns into the
local row: the writer refuses an empty id with a `StateError` before it writes
anything.

### Updating

When updating, pass `baseUpdatedAt` — the version the edit was made on. This
enables conflict detection. `replaceAndEnqueueDiff` works out which fields
changed:

```dart
final edited = todo.copyWith(title: 'Buy oat milk');

await writer.replaceAndEnqueueDiff(
  before: todo,
  after: edited,
  baseUpdatedAt: todo.updatedAt,
);
```

`changedFields` — the set of fields the edit changed — is what a merge keeps
from this device; the other fields are the server's. Edits of one row that no
push has taken yet are one operation: toggling `completed` twice is one
request.

### Deleting

Mark the row locally and queue the delete, together:

```dart
await writer.writeAndEnqueueDelete(
  localWrite: () => (db.update(db.todos)..where((t) => t.id.equals(todo.id)))
      .write(TodosCompanion(deletedAtLocal: Value(DateTime.now().toUtc()))),
  id: todo.id,
  baseUpdatedAt: todo.updatedAt,
);
```

A delete made on another device arrives with a pull as a tombstone: the row
is kept, with `deletedAt` set — filter on it, as the queries above do.

## Synchronization

### Manual Sync

```dart
final stats = await engine.sync();
print('Pushed: ${stats.pushed}, Pulled: ${stats.pulled}');

// The whole result: counts, kinds, stuck operations, the first error
final run = await engine.syncRun();
```

`sync()` performs push (sending from outbox), then pull (fetching from
server). A call for a kind that is already syncing joins that run when the run
does what it asks, and runs what it does not cover after it.

### Sync by Type

```dart
final stats = await engine.sync(pushKinds: {'todos'}, pullKinds: {'todos'});

// Push only — a "send now"
await engine.sync(pullKinds: const {});
```

### Automatic Sync

```dart
engine.startAuto(interval: const Duration(minutes: 5));

// Stop
engine.stopAuto();
```

Or push right after every write: `SyncConfig(pushOnEnqueue: true)`,
switchable with `engine.setPushOnEnqueue(...)`. A send that fails for want of
a connection is then tried again by itself.

### Full Resync

Resets cursors and re-fetches all data:

```dart
final stats = await engine.fullResync();

// With local data clearing, and the whole result
final run = await engine.fullResyncRun(clearData: true);
```

### Event Monitoring

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncRunStarted(:final runId, :final kinds, :final trigger):
      print('Run #$runId ($trigger): $kinds');
    case SyncCompleted(:final runId, :final took):
      print('Run #$runId done in ${took.inMilliseconds}ms');
    case SyncErrorEvent(:final error):
      print('Sync error: $error');
    case ConflictDetectedEvent(:final conflict):
      print('Conflict: ${conflict.kind}/${conflict.entityId}');
    case _:
      break;
  }
});
```

Event types: `SyncRunStarted`, `SyncStarted`, `SyncProgress`, `SyncCompleted`,
`SyncErrorEvent`, `FullResyncStarted`, `ConflictDetectedEvent`,
`ConflictResolvedEvent`, `ConflictUnresolvedEvent`, `DataMergedEvent`,
`CacheUpdateEvent`, `OperationPushedEvent`, `OperationFailedEvent`,
`PullPageProcessedEvent`, `PushBatchProcessedEvent`. `SyncEvent` is sealed: a
`switch` names every case or ends with `_`.

### Resource Cleanup

```dart
engine.dispose();
```

Call `dispose()` on shutdown — it stops auto-sync and closes the stream controller.

## Full Example

```dart
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

import 'main.drift.dart';

// 1. Table
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

// 2. Database
@DriftDatabase(
  tables: [Todos],
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;
}

Future<void> main() async {
  final db = AppDatabase();

  // 3. Transport
  final transport = RestTransport(
    base: Uri.parse('https://api.example.com'),
    token: () async => 'Bearer my-token',
  );

  // 4. SyncEngine
  final todoSync = db.todos.syncTable(
    kind: 'todos',
    fromJson: Todo.fromJson,
    toJson: (t) => t.toJson(),
    getId: (t) => t.id,
    getUpdatedAt: (t) => t.updatedAt,
  );
  final engine = SyncEngine(db: db, transport: transport, tables: [todoSync]);

  // 5. Monitoring
  engine.events.listen(print);

  // 6. Creating a record: the row and its operation in one transaction
  final now = DateTime.now().toUtc();
  // Any id generator works. For production apps, consider `package:uuid`.
  final todoId = 'todo-${now.microsecondsSinceEpoch}';
  await db.syncWriter().forTable(todoSync).insertAndEnqueue(
    Todo(id: todoId, title: 'Buy milk', completed: false, updatedAt: now),
  );

  // 7. Sync
  final stats = await engine.sync();
  print('Pushed: ${stats.pushed}, Pulled: ${stats.pulled}');

  // 8. Auto-sync
  engine.startAuto(interval: const Duration(minutes: 5));

  // 9. Remember to dispose on shutdown
  engine.dispose();
  transport.close();
  await db.close();
}
```
