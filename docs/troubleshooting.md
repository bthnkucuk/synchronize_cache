---
sidebar_position: 14
---
# Troubleshooting & FAQ

Diagnostics and solutions for common `offline_first_sync_drift` issues.

---

## 1. build_runner Errors / "Missing implementations"

**Symptoms:** `Missing concrete implementations of ...`, `*.g.dart` files not found.

**Solution:**

```bash
dart run build_runner clean
dart run build_runner build --delete-conflicting-outputs
```

Check dependencies (`drift: ^2.26.1`, `drift_dev: ^2.26.1`, `build_runner: ^2.4.15`) and the DB class:

```dart
// @DriftDatabase + part '*.g.dart':
class AppDatabase extends _$AppDatabase with SyncDatabaseMixin { ... }
//                       ^ With underscore

// .drift files:
class AppDatabase extends $AppDatabase with SyncDatabaseMixin { ... }
//                       ^ Without underscore
```

---

## 2. "SyncOutbox table not found" / "SyncCursors table not found"

**Cause:** `sync_tables.drift` is not included.

**Solution:** Add `include` to `@DriftDatabase`:

```dart
@DriftDatabase(
  tables: [Todos],
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
)
class AppDatabase extends _$AppDatabase with SyncDatabaseMixin { ... }
```

Rebuild: `dart run build_runner build --delete-conflicting-outputs`

---

## 3. Sync works but data does not appear in UI

**Cause 1:** `deletedAt` is not filtered. The `SyncColumns` mixin adds `updatedAt`, `deletedAt`, `deletedAtLocal`. During pull, records with `deletedAt != null` are inserted into the DB but marked as deleted.

```dart
// Wrong:
select(todos).get();
// Correct:
(select(todos)..where((t) => t.deletedAt.isNull())).get();
```

**Cause 2:** Incorrect `fromJson`. It must parse all fields, including `updatedAt` and `deletedAt`.

**Cause 3:** The server returns data without `updatedAt` (or `updated_at`) and `id`. `PullService` will throw a `ParseException` if these fields are missing.

---

## 4. Conflicts Occur Constantly

**Cause 1:** Incorrect `baseUpdatedAt`. This is the record's timestamp at the last known state. The server compares it with the current `updatedAt` and returns 409 on mismatch.

```dart
final op = UpsertOp.create(
  kind: 'todos',
  id: todo.id,
  localTimestamp: DateTime.now().toUtc(),
  payloadJson: todo.toJson(),
  baseUpdatedAt: todo.updatedAt, // current updatedAt from local DB
);
```

**Cause 2:** The server updates `updatedAt` even without actual changes.

**Cause 3:** Timezone mismatch. All timestamps must be in UTC.

---

## 5. MaxRetriesExceededException

**Dual retry architecture:**

1. **RestTransport._withRetry()** — retries HTTP requests on 429, 5xx, and network errors. `maxRetries` (5), `backoffMin` (1 sec), `backoffMax` (2 min).
2. **PushService._pushBatch()** — retries the batch on transport exceptions. `maxPushRetries` (5) from `SyncConfig`.

In the worst case, a single operation is retried up to `maxRetries * maxPushRetries` times.

**Solution:**

```dart
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer $token',
  maxRetries: 10,
  backoffMax: Duration(minutes: 5),
);

final engine = SyncEngine(
  db: database, transport: transport, tables: [...],
  config: SyncConfig(maxPushRetries: 10),
);
```

Check the server: `await transport.health()` (GET `/health` -> 2xx).

---

## 6. Data Gets Duplicated

**Cause 1:** No primary key defined. `PullService` uses `InsertMode.insertOrReplace` — without a PK, each pull creates a new record.

```dart
class Todos extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();

  @override
  Set<Column> get primaryKey => {id};  // required
}
```

**Cause 2:** `id` is regenerated on the client for each operation instead of using a stable identifier.

**Cause 3:** `opId` is not unique. Use UUID for each operation.

---

## 7. Outbox Grows Indefinitely

**Cause 1:** The server returns errors. `ackOutbox()` is only called for successful operations.

Diagnostics:

```dart
engine.events.listen((event) {
  if (event is OperationFailedEvent) {
    print('Failed: ${event.kind}/${event.entityId}, error: ${event.error}');
  }
});
```

An operation the server keeps rejecting (`400`, `422` …) is set aside after
`maxOutboxTryCount` attempts and reported by `engine.getStuckOperations()`;
see [Failed operations and the retry budget](sync-engine.md#failed-operations-the-retry-budget-and-stuck-operations).
Being offline, an expired token or a `5xx` never uses up that budget.

**Cause 2:** Conflicts are not resolved, `skipConflictingOps = false` (default).

```dart
SyncConfig(
  skipConflictingOps: true,  // remove unresolved from outbox
  // or
  conflictStrategy: ConflictStrategy.serverWins,
)
```

**Manual cleanup:**

```dart
await db.purgeOutboxOlderThan(DateTime.now().subtract(Duration(days: 7)));
```

---

## 8. fullResync() Is Slow

`fullResync()` does not accept a `kinds` parameter — all tables are synced. Sequence: push outbox -> reset cursors -> optionally clear tables -> pull all data from scratch.

**Tuning pageSize:**

```dart
SyncConfig(pageSize: 1000)  // default is 500; reduce for low-end devices
```

**Server-side optimization:**
- Index on `(updated_at, id)` for the pull endpoint
- Cursor-based pagination via `nextPageToken`
- gzip response compression

**Run frequency:** Default `fullResyncInterval: Duration(days: 7)`. When calling `sync()`, full resync is triggered automatically if the interval has elapsed.

```dart
SyncConfig(fullResyncInterval: Duration(days: 30))
```

---

## 9. Schema Migration with Sync Tables

Tables `sync_outbox` and `sync_cursors` are created by Drift via `include` during `onCreate`. On subsequent migrations they already exist.

```dart
@override
int get schemaVersion => 2;

@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) async => await m.createAll(),
  onUpgrade: (m, from, to) async {
    if (from < 2) {
      await m.createTable(projects);
      // sync_outbox and sync_cursors already exist since version 1
    }
  },
);
```

After changing the structure of a synced table, it is recommended to call `fullResync(clearData: true)`.

---

## 10. Multiple Databases / Multiple SyncEngines

Each DB has its own `sync_outbox` / `sync_cursors`. They are isolated. (Two
engines over **one** database are something else: see §11.)

```dart
// Two independent DBs:
class TodoDatabase extends _$TodoDatabase with SyncDatabaseMixin { ... }
class ChatDatabase extends _$ChatDatabase with SyncDatabaseMixin { ... }

// Two engines with different transports:
final todoEngine = SyncEngine(db: todoDb, transport: todoTransport, tables: [todoTable]);
final chatEngine = SyncEngine(db: chatDb, transport: chatTransport, tables: [msgTable]);
```

For a single DB with different servers — use one SyncEngine with a custom `TransportAdapter` that routes requests by `kind`, or one engine per group of kinds, each with its transport: an engine sends only the kinds of its tables, and each pushes after its own writes. The full-resync bookkeeping is the database's, so let one of them pull — see [Several Engines on One Database](./sync-engine.md#several-engines-on-one-database).

---

## 11. Two Engines on One Database (Web Tabs, Isolates)

§10 is about separate databases. One database with **two engines for the
same kinds** is what you get, often without meaning to, when (engines for
different kinds are another matter: each sends only its own — see
[Several Engines on One Database](./sync-engine.md#several-engines-on-one-database)):

- **the app is open in two browser tabs.** With drift's shared-worker storage
  both tabs use the same database, but each tab builds its own `SyncEngine`
  (and its own live-updates connection);
- **a background isolate** (WorkManager, a `compute` that syncs) builds an
  engine over the database the UI isolate also syncs.

What happens then:

- **Both push the same outbox.** Each engine takes the queued operations
  without knowing the other has them: an operation can go out twice. The
  second copy carries the same `X-Idempotency-Key`, so a server that honours
  it answers without applying it again; one that does not may answer `409`
  — a conflict with your own write, resolved by the strategy, or put before
  the user by a `manual` resolver.
- **Both pull**, every wake twice, and the same conflict may be asked about
  in both tabs.
- **Writes in one tab do not start a push in the other.** `pushOnEnqueue`
  hears only its own tab's writes; the other tab's engine sends them at its
  next sync.
- **Coalescing stays safe.** An operation a push has taken is marked in the
  database, so no tab folds an edit into an operation another tab's engine
  is sending.
- **With `unsafeIndexedDb` (no shared worker) the tabs can overwrite each
  other's writes** — drift cannot serialize them. See
  [On the Web](./flutter-integration.md#11-on-the-web-where-the-database-lives).

What to do: **let one engine sync a database.**

- **Web:** elect one syncing tab. The Web Locks API does it without a server:
  the tab that holds the lock `sync:<database>` builds the engine and the
  live-updates listener; the others only read and write the database, which
  they share. When the syncing tab closes, the lock passes to a waiting tab.

  ```dart
  import 'dart:async';
  import 'dart:js_interop';

  import 'package:web/web.dart' as web;

  /// Calls [lead] once this tab holds the lock, and holds it for as long as
  /// the tab lives.
  void whenSyncingTab(String database, void Function() lead) {
    web.window.navigator.locks.request(
      'sync:$database',
      ((web.Lock? lock) {
        lead();
        return Completer<void>().future.toJS;
      }).toJS,
    );
  }
  ```

  The syncing tab does not hear the other tabs' writes, so let it follow the
  outbox rather than rely on `pushOnEnqueue`: `SyncCoordinator(engine: engine,
  pushOnOutboxChanges: true)` pushes when the pending count changes, whoever
  wrote. The other tabs can show "syncing in another tab" and the outbox
  state (`watchOutboxEntries` works on any tab, with or without an engine —
  `SyncDatabaseMixin.watchOutboxEntries`).
- **Isolates:** keep the engine in one isolate and share the database with
  the others through one connection (`DriftIsolate` / drift's
  `computeWithDatabase`), so every write goes through the same SQLite
  connection. A background task that must sync on its own (the app is not
  running) builds its engine only while no other isolate has one.

---

## 12. Memory Issues

**Large pageSize:** Each pull page is loaded entirely into memory and inserted as a batch.

```dart
SyncConfig(pageSize: 50)  // for memory-constrained devices
```

**Many tables:** `pullKinds()` processes sequentially, but cumulative consumption grows. Use `sync(kinds: {'todos'})` for selective sync.

**`dispose()` leak:** `SyncEngine` contains `StreamController.broadcast()`. Always call `engine.dispose()`.

**Large outbox:** Monitor size, clean up via `purgeOutboxOlderThan()`.

---

## Diagnostics via Events

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncStarted():       print('Started: ${event.phase}');
    case SyncProgress():      print('Progress: ${event.done}/${event.total}');
    case SyncCompleted():     print('Done in ${event.took.inMilliseconds}ms');
    case SyncErrorEvent():    print('Error: ${event.error}');
    case ConflictDetectedEvent(): print('Conflict: ${event.conflict}');
    case OperationFailedEvent():  print('Failed: ${event.kind}/${event.entityId}');
    default: break;
  }
});
```

---

## Exception Table

| Exception | When It Occurs |
|---|---|
| `NetworkException` | Server unreachable, timeout |
| `TransportException` | Invalid HTTP response (`statusCode`) |
| `DatabaseException` | Error writing to local DB |
| `ConflictException` | Unresolved conflict (`kind`, `entityId`) |
| `MaxRetriesExceededException` | Retry limit exceeded (`attempts`, `maxRetries`) |
| `ParseException` | JSON parsing error |
| `SyncOperationException` | General sync error (`phase`) |

```dart
try {
  await engine.sync();
} on MaxRetriesExceededException catch (e) {
  print('Server unavailable after ${e.attempts} attempts');
} on NetworkException catch (e) {
  print('Network: ${e.message}');
} on SyncException catch (e) {
  print('Sync error: $e');
}
```
