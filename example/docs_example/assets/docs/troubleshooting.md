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

Check dependencies (`drift: ^2.35.0`, `drift_dev: ^2.35.0`, `build_runner: ^2.16.1`, Dart SDK `^3.13.0`) and the DB class:

```dart
// @DriftDatabase + part '*.g.dart':
class AppDatabase extends _$AppDatabase with SyncDatabaseMixin { ... }
//                       ^ With underscore

// .drift files:
class AppDatabase extends $AppDatabase with SyncDatabaseMixin { ... }
//                       ^ Without underscore
```

---

## 2. "SyncOutbox table not found" / "SyncOutboxMeta table not found" / "SyncCursors table not found"

**Cause:** `sync_tables.drift` is not included — or, for a database that existed before you added sync, a migration did not create the tables (see §9).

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

**Cause 1:** `deletedAt` is not filtered. The `SyncColumns` mixin adds `updatedAt`, `deletedAt`, `deletedAtLocal`. During pull, a tombstone (`deletedAt != null`) is written over the local row, which stays in the table marked as deleted. A tombstone of a row this device never had is not stored (`CacheUpdateEvent.unknownDeletes`).

```dart
// Wrong:
select(todos).get();
// Correct:
(select(todos)..where((t) => t.deletedAt.isNull())).get();
```

**Cause 2:** Incorrect `fromJson`. It must parse all fields, including `updatedAt` and `deletedAt`.

**Cause 3:** The server returns rows without `updatedAt` (or `updated_at`) or `id`. A row `fromJson` cannot read is skipped and reported as a `SyncErrorEvent` carrying a `ParseException` with its id ("… could not be read"), and counted in `SyncStats.errors`. The cursor moves to the last row of the page that names both, and stays where it was when none does. With `SyncConfig(skipInvalidPulledRows: false)` the pull fails with a `ParseException` instead, which is useful while developing.

**Cause 4:** The database refuses the row — a constraint, a value longer than its column allows. The row is skipped the same way, as a `SyncErrorEvent` carrying a `DatabaseException` with its id ("… could not be stored"), counted in `SyncStats.errors`; the rest of the page is stored.

---

## 4. Conflicts Occur Constantly

**Cause 1:** Incorrect `baseUpdatedAt`. It is the server version the edit was made on: the `updatedAt` of the row as the server last returned it, read before the edit. The server compares it with its current `updatedAt` and answers `409` on a mismatch. An app that stamps `updatedAt` on every edit and passes the edited row's value sends a version the server never had, so every edit conflicts.

```dart
final op = UpsertOp.create(
  kind: 'todos',
  id: before.id,
  localTimestamp: DateTime.now().toUtc(),
  payloadJson: edited.toJson(),
  baseUpdatedAt: before.updatedAt, // the version the edit was made on
);
```

**Cause 2:** The server updates `updatedAt` even without actual changes.

**Cause 3:** Timezone mismatch. All timestamps must be in UTC.

**Cause 4:** Two devices made the same edit. Such a conflict settles itself without asking, because the server already has every field the operation changed, and is reported as `ConflictResolvedEvent(alreadyOnServer: true)`. If it still asks although nothing differs, the difference is a field the app writes on every edit, such as a device id: name it in `SyncConfig(stampFields: {'device_id'})`. The version, `created_at` and the id never count.

---

## 5. "Request failed after N attempts" / MaxRetriesExceededException

The engine sends a batch once; the transport repeats requests. `RestTransport`
repeats a request answered `429` or `5xx`, or one that did not get through, up
to `maxRetries` (5) more times. It waits `backoffMin` (1 s), then twice as long
each time up to `backoffMax` (2 min), or as long as the server's `Retry-After`
asks. A server that asks for longer than `backoffMax` is not asked again within
the call: the request fails at once and carries the wait
(`TransportException.retryAfter`). A request that never got through ends with
`NetworkException: Request failed after 6 attempts`; one the server kept
refusing ends with the `TransportException` of its last answer. Neither counts
against the operation's retry budget. The operation stays queued for the next
sync, and with `SyncConfig(pushOnEnqueue: true)` the engine schedules that sync
itself (`SyncTrigger.retry`, never before the server's `Retry-After`).

`MaxRetriesExceededException` comes only from
`SyncConfig(retryTransportErrorsInEngine: true)`: the engine then repeats a
`transport.push` that throws, up to `maxPushRetries` times. Leave it off with a
transport that retries by itself, such as `RestTransport`.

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
);
```

Check the server: `await transport.health()` (GET `/health` -> 2xx).

---

## 6. Data Gets Duplicated

**Cause 1:** No primary key defined. The engine writes the rows it gets from the server (pulled, written back after a push, chosen in a conflict) with an upsert on the primary key (`insertOnConflictUpdate`). Without a key drift cannot build that upsert ("Table has no primary key, so a conflict target is needed"): every pulled row is skipped and reported as a `SyncErrorEvent` (a `DatabaseException`, "… could not be stored"), and the server's answer to a push is not written back — the operation is acknowledged, the row keeps what this device wrote, and the answer is reported the same way. Both count in `SyncStats.errors`. Declare the key.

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

**Cause 2:** Conflicts wait for a decision.

```dart
SyncConfig(
  conflictStrategy: ConflictStrategy.serverWins, // the server's version wins
  // or, for `manual` without a resolver:
  skipConflictingOps: true,  // give the edit up: the row becomes the server's
)
```

A conflict that waits for a decision (the `manual` strategy without an answer,
or `DeferResolution`) keeps its operation queued, also across restarts.
`engine.getUnresolvedConflicts()` lists those conflicts with the server's row,
`OutboxEntry.hasUnresolvedConflict` marks their rows, and
`engine.resumeConflicts()` pushes their kinds so each is asked about again.
`skipConflictingOps: true` gives the edit up instead when nobody can decide it
(`manual` without a resolver): the operation is removed and the row becomes the
server's. A `DeferResolution` keeps its operation queued with it on too.

**Giving up on operations:** an operation the server keeps refusing is stuck
after `maxOutboxTryCount` attempts; `engine.dropStuckOperations()` removes it
and puts its row back the way the server has it. `db.purgeOutboxOlderThan(threshold, kinds: {...})`
is not cleanup: everything in the outbox is a change the server has not got
yet, so it throws those changes away and leaves the local rows looking synced.
Use it only to give up on purpose, for one kind when you can.

```dart
await engine.dropStuckOperations();
```

---

## 8. fullResync() Is Slow

`fullResync()` does not accept a `kinds` parameter; it resyncs every kind of the engine. Sequence: push the engine's queued operations -> reset its cursors (and, with `clearData`, delete the synced rows, keeping those with operations queued) -> pull everything from the start. A resync that is cut off (the connection drops, the app closes) is continued from the cursors it reached by the next sync that pulls, instead of starting over. Only `fullResync(clearData: true)` always starts over.

**Tuning pageSize:**

```dart
SyncConfig(pageSize: 1000)  // default is 500; reduce for low-end devices
```

**Server-side optimization:**
- Index on `(updated_at, id)` for the pull endpoint
- Cursor-based pagination via `nextPageToken`
- gzip response compression

**Run frequency:** Default `fullResyncInterval: Duration(days: 7)`. The first `sync()` that pulls after the interval runs it; a push-only sync (`pullKinds: const {}`, the push after a write) never does.

```dart
SyncConfig(fullResyncInterval: Duration(days: 30))
```

---

## 9. Schema Migration with Sync Tables

The `include` brings three tables (`sync_outbox`, `sync_outbox_meta` and `sync_cursors`) and the outbox indexes. `m.createAll()` in `onCreate` creates them for a new database. A database that existed before you added sync needs a migration that creates all three and calls `ensureSyncIndexes()`: see [Migration Structure](./migration.md#5-migration-structure-and-schemaversion).

```dart
@override
int get schemaVersion => 2;

@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) async => await m.createAll(),
  onUpgrade: (m, from, to) async {
    if (from < 2) {
      await m.createTable(projects);
      // the sync tables already exist since version 1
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

For a single DB with different servers — use one SyncEngine with a custom `TransportAdapter` that routes requests by `kind`, or one engine per group of kinds, each with its transport: an engine sends only the kinds of its tables, and each pushes after its own writes. The full-resync bookkeeping is the database's, and an engine pulls only its own kinds: give an engine whose kinds are only ever sent push-only work and leave the resyncs to the other — see [Several Engines on One Database](./sync-engine.md#several-engines-on-one-database).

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

**Many tables:** `sync()` runs one run per kind, and the runs go in parallel, so a page of every kind can be in memory at once (a full resync pulls the kinds one after another). Sync fewer kinds at a time with `sync(pullKinds: {'todos'})`.

**`dispose()` leak:** `SyncEngine` contains `StreamController.broadcast()`. Always call `engine.dispose()`.

**Large outbox:** watch `engine.watchPendingPushCount()` and `engine.getStuckOperations()`. A large outbox is unsent work: let it go out, or give up on stuck operations with `dropStuckOperations()`. `purgeOutboxOlderThan()` throws unsent edits away.

---

## 13. ArgumentError: a kind "this engine has no table for"

An engine acts on its own kinds only, those of its tables (`engine.kinds`).
`sync()`, `syncRun()`, `resumeConflicts()` and the stuck-operation methods
throw this when `pushKinds`, `pullKinds` or `kinds` name another kind: a typo,
or a kind another engine on the same database syncs. Reads such as
`getOutboxEntries` are not filtered.

## 14. StateError: "This SyncEngine was disposed"

`sync()`, `fullResync()`, `startAuto()`, `setPushOnEnqueue()` and
`resumeConflicts()` throw it on a disposed engine. Usually a timer or a
lifecycle handler fired after a sign-out disposed the engine: check
`engine.isDisposed`, or cancel the handler when you dispose the engine.

## 15. DatabaseOwnerException: "This database is synced for …"

`This database is synced for "alice", and "bob" may not sync it: its outbox and
cursors are that user's.` The database was claimed for another user than the
one the app opened it for — by `db.claimSyncOwner(user)`, or by an engine made
with `SyncEngine(owner:)` (`createRestSyncEngine(owner:)`), which claims it
before it first sends or changes anything. Nothing was changed and nothing was
sent: an engine refuses before any request, and also says so on `events` as a
`SyncErrorEvent`.

- **The app opened the wrong database.** One database per user: name it after
  the user (and the device), and open the signed-in user's own — see
  [Users](./sync-engine.md#users).
- **The owner is not a stable id.** Claim with the user's id, not an e-mail or a
  display name that can change; an empty one is an `ArgumentError`.
- **A database handed to another user on purpose.** Wipe the first user's data
  and every row of `sync_cursors` (their cursors are no good to the next user
  either): the claim goes with them, and the next claim is the new user's.

It is a `DatabaseException`, not retried: a retry would meet the same claim.

## 16. StateError: "The entity id of a … row is empty"

A writer was given an entity whose id is empty (`getId` returned `''`, or the
model's `id` was never set). The engine keys a row, its operations and its
version on the id, and an empty one is a server-assigned id that is not
assigned yet: nothing would put the server's id into the local row. Nothing was
written. Make the id on the device before the first write — a UUID
(`package:uuid`) or any generator of your own. Without `getId`, an entity whose
`id` is empty or missing fails the same way, with "Cannot determine entity id
for kind …".

## 17. "doesn't conform to the bound 'SyncDatabaseMixin'"

`SyncEngine`, `SyncWriter`, `SyncRepository`, `createRestSyncEngine` and the
wake listener's classes take a database `with SyncDatabaseMixin` since 0.3
(`DB extends SyncDatabaseMixin`). Add the mixin to the database class (see §2);
in generic code, bound the type parameter the same way; a mock or an
engine-less listener typed `GeneratedDatabase` takes `SyncDatabaseMixin`. The
same cause makes `syncWriter` or `insertAndEnqueue` "isn't defined" for a
database without the mixin. See [From 0.2 to 0.3](./migration.md#from-02-to-03).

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
| `DatabaseException` | Error writing to local DB; on `events`, a pulled row or a push's answer the database refused (skipped, counted in `SyncStats.errors`) |
| `DatabaseOwnerException` | A `DatabaseException`: the database is synced for another user (§15) |
| `ConflictException` | Not thrown by the engine: an unresolved conflict is a `ConflictUnresolvedEvent`, and its operation stays queued (`engine.getUnresolvedConflicts()`) unless `skipConflictingOps` gives it up |
| `MaxRetriesExceededException` | Only with `SyncConfig(retryTransportErrorsInEngine: true)`: the engine's own retries of a throwing `transport.push` ran out (`attempts`, `maxRetries`) |
| `ParseException` | JSON parsing error; on `events`, a pulled row or a push's answer the app could not read (skipped, counted in `SyncStats.errors`) |
| `SyncOperationException` | General sync error (`phase`) |

```dart
try {
  await engine.sync();
} on NetworkException catch (e) {
  print('Network: ${e.message}');
} on TransportException catch (e) {
  print('Server answered ${e.statusCode}');
} on SyncException catch (e) {
  print('Sync error: $e');
}
```
