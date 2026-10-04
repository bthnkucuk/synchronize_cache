---
sidebar_position: 12
---
# Migrations and Schema Evolution

The library uses Drift's standard migration system (`schemaVersion`, `MigrationStrategy`).

---

## From 0.2 to 0.3

`offline_first_sync_drift` 0.3.0 breaks the API in a few places. None of it touches your schema: `schemaVersion` stays as it is, and no table changes. `offline_first_sync_drift_rest` and `sync_socket_wake_listener` follow it — their next releases require `^0.3.0`.

```yaml
dependencies:
  offline_first_sync_drift: ^0.3.0
```

### 1. The database type is `SyncDatabaseMixin`

`SyncEngine`, `SyncWriter`, `SyncRepository`, `createRestSyncEngine` and the wake listener's `SocketWakeListener`, `NetworkSyncHandler` and `AppLifecycleSyncHandler` are generic over `DB extends SyncDatabaseMixin` instead of `DB extends GeneratedDatabase`. A database without the mixin used to compile and fail when the engine or the writer was made (`ArgumentError: Database must implement SyncDatabaseMixin`); now it does not compile.

- With your database class as the type — `SyncEngine<AppDatabase>`, `createRestSyncEngine(db: appDatabase, …)` — there is nothing to do.
- Code generic over the database changes its bound:

```dart
// 0.2
SyncEngine<DB> buildEngine<DB extends GeneratedDatabase>(DB db) => …;

// 0.3
SyncEngine<DB> buildEngine<DB extends SyncDatabaseMixin>(DB db) => …;
```

- A type argument `GeneratedDatabase` — a mocked `SyncEngine<GeneratedDatabase>` in a test, a `SocketWakeListener<GeneratedDatabase>.channel(…)` without an engine — becomes `SyncDatabaseMixin` (or your database class).
- `db.insertAndEnqueue(…)`, `db.replaceAndEnqueue(…)`, `db.syncWriter()` and the other one-liners exist only on databases `with SyncDatabaseMixin`.

### 2. An engine syncs its own kinds

`sync()` / `syncRun()` with `pushKinds`, `pullKinds` or `kinds` that name a kind the engine has no table for throw an `ArgumentError`; so do `resumeConflicts(kinds:)`, `getStuckOperations`, `retryStuckOperations`, `dropStuckOperations(kinds:)` and `PushService.pushAll(kinds:)`. Without `kinds` they act on the engine's kinds (`engine.kinds`), no longer on everything queued in the database.

- One engine per database: nothing changes.
- Several engines on one database (a batch transport for one kind beside the main engine): name each engine's own kinds to it. Its full resync, its push after a write and its stuck operations leave the other engine's operations alone.

### 3. Name the user a database is synced for

A database holds one user's queue and cursors, and nothing in them says whose they are: an engine of another user on it would push the first user's queued changes with its own credentials, and pull its own rows into the first user's tables. Give every user a database of their own — and let the library check it:

```dart
final db = AppDatabase(openDatabaseOf(userId)); // one database per user
await db.claimSyncOwner(userId); // a DatabaseOwnerException if it is another user's

final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: tables,
  owner: userId, // the engine claims and checks the same
);
```

- The first claim is kept — in `sync_cursors`, no new table — and a claim for anybody else throws a `DatabaseOwnerException` (a `DatabaseException`: not retried) and changes nothing. A database synced with 0.2 has no claim yet; the first claim makes it that user's.
- With `owner`, an engine refuses another user's database before it sends or changes anything: `sync`, `syncRun`, `fullResync`, `resumeConflicts`, `retryStuckOperations` and `dropStuckOperations` throw, and the push after a write, the automatic sync and the retries report it as a `SyncErrorEvent`. `createRestSyncEngine(owner:)` passes it on. Without `owner` nothing is checked, as in 0.2.
- `claimSyncOwner` right after opening the database refuses before a screen shows it. Use a stable id of the user, not a display name.
- Handing a database to another user means wiping the first one's data — and every row of `sync_cursors`, which says where that user's pulls got to. The claim is one of those rows and goes with them.

### 4. Make entity ids on the device

`SyncableTable.idOf` throws a `StateError` for an empty id, also one that `getId` returns, so `insertAndEnqueue` and the other writes stop before they write anything. An empty id is a server-assigned id that is not assigned yet — the REST transport sends it as a `POST` to the collection — and the engine cannot follow it: the placeholder row stayed beside the server's record, and every later upsert of it was another `POST`. Create the id on the device (a UUID) before the first write.

### 5. `PullService` answers with `PullStats`

`PullService.pullKind` and `pullKinds` return `PullStats` — `pulled`, the rows received, and `errors`, the rows skipped — instead of the received count:

```dart
// 0.2
final received = await pull.pullKind('todos');

// 0.3
final received = (await pull.pullKind('todos')).pulled;
```

### 6. A skipped pulled row is an error of the run

Nothing to change in code, but the numbers move: a pulled row the pull skips (`SyncConfig.skipInvalidPulledRows`, the default) counts in `SyncStats.errors` — on `sync()`, `syncRun()`, `fullResyncRun()` and `SyncCompleted` — and in the new `PullStats.errors`. A row the app cannot read is still a `ParseException` ("… could not be read"); a row the database refuses (a constraint, a value too long for its column) is now a `DatabaseException` ("… could not be stored"). Code that took a `SyncErrorEvent` with a `ParseException` for "a row was skipped" should take one with a `DatabaseException` and a `kind` the same way.

A push the server took whose answer cannot be written back — `fromJson` throws on it — is acknowledged now (it used to fail the push, and the operation was sent again at every sync); the row is reported as a `SyncErrorEvent` and counted in `SyncStats.errors`.

### 7. What else behaves differently

Nothing to change unless your code relies on the old behaviour; the CHANGELOG's "Changed" and "Fixed" have the details.

- **Edits of one row are one operation.** `SyncWriter` (`db.syncWriter()`, `SyncRepository`) folds an edit into the queued upsert of the same row that no push has taken yet, which goes out under the first edit's `opId`. `coalesce: false` keeps one operation per write; `db.enqueue(op)` never folds.
- **A row with operations queued shows this device's version.** The pull, the push's write-back, a resolution and `fullResync(clearData: true)` leave it as it is; a pulled version of it is not stored (`CacheUpdateEvent.waiting`) and meets the queued operation as a conflict.
- **`TableConflictConfig.timestampField` is read** by `lastWriteWins`, and is null by default (it defaulted to `'updatedAt'` and was never read). Set it only for a record that carries its own edit time.
- **Merges are reported differently.** `MergeInfo.serverFields` and `DataMergedEvent.serverFields` name only the server fields that differ from the local ones, system fields included; `DataMergedEvent` comes for every merge, the `merge` strategy's and a resolver's `AcceptMerged` too.
- **Stuck operations are all of them.** `getStuckOperations()`, `retryStuckOperations()` and `dropStuckOperations()` cover every stuck operation, not the oldest 100; `getStuckOutbox` / `OutboxService.getStuck` return every one unless given a `limit`.
- **`purgeOutboxOlderThan` takes `kinds`** and removes the purged operations' `sync_outbox_meta` rows too.
- **A server row is written whole, nulls included.** A nullable column the server never sends — a draft, the path of a cached file — is written back to null by every pull, every push's answer and the weekly full resync of a table with drift's own data class; it used to keep its value. Leave it out of `toInsertable`, or keep it in a table of its own: see [A Column Only the Device Fills](database-tables.md#a-column-only-the-device-fills).
- **`skipConflictingOps` gives up only a conflict nobody can decide** (the `manual` strategy without a resolver). A `DeferResolution`, a resolution whose write did not go through and a record that kept changing keep their operation queued with it on too; to give edits up on a conflict, use `serverWins` or a resolver that answers `DiscardOperation`.
- **`sync_outbox_meta`:** `last_tried_at` is written when a push takes an operation, not only when it fails; while a conflict waits for a decision, `last_error` holds `Unresolved conflict: ` and the server's row.
- **`ConflictService.resolve` takes a named `runId`:** a class that implements or overrides it, such as a test double, adds the parameter.
- **What the database fails is a `DatabaseException` naming SQLite's code.** A pulled page it cannot store (a full disk) is not stored at all, and the pull throws a `DatabaseException` ("… (SQLITE_FULL: …)") — it was a `SyncOperationException` around drift's `CouldNotRollBackException`; a `SyncWriter` write SQLite rolled back by itself throws one too, instead of drift's `CouldNotRollBackException`. A constraint a pulled row breaks is still skipped and reported.
- **A full resync goes on after a kind fails:** one `SyncErrorEvent` for each kind whose pull failed, the other kinds pulled all the same, the first failure thrown at the end.
- **An integer version is milliseconds since the epoch** (`parseServerTimestamp`), and a pulled page of which no row has a readable version is reported as a `ParseException`.
- **A `SyncWriter` refuses text a device cannot read back the same** — half an emoji, a NUL (U+0000) anywhere, a byte order mark (U+FEFF) at the start — in a payload and in the id of every operation it queues, with an `ArgumentError` naming the field (`id` for the id), and writes nothing. A NUL used to be written as it was, and a browser read it back cut. Strip control characters where text comes in — a NUL is never typed, it comes from a cut buffer or an import — drop a leading U+FEFF where a file is decoded, and make ids of plain text (a UUID). See [Text a Device Can Read Back](database-tables.md#text-a-device-can-read-back).
- **`SyncOperationException.toString()` says its cause** on a second line, as every `SyncException` does.

### Not removed in 0.3

The API deprecated in 0.2 (section 0 below) is still there: `sync(kinds:)`, the four app-flow flags of `SyncConfig`, `SyncCoordinator.outboxPollInterval` and `fromLegacyConfig`, and `SyncDatabaseMixin.onOutboxCommitted` (deprecated in 0.3 for `addOutboxCommittedListener`). Move off them; they go in a later release.

---

## 0. API Changes in 0.2

This section summarizes the user-facing API updates of 0.2.

### Summary

- `SyncEngine.sync(kinds: ...)` is now legacy (deprecated alias).
- New explicit filters: `sync(pushKinds: ..., pullKinds: ...)`.
- App-flow flags in `SyncConfig` are now legacy:
  - `pullOnStartup`
  - `pushImmediately`
  - `reconcileInterval`
  - `lazyReconcileOnMiss`
- New orchestration layer: `SyncCoordinator`.
- New registration sugar: `db.myTable.syncTable(...)`.
- New changed-fields automation:
  - `ChangedFieldsDiff`
  - `replaceAndEnqueueDiff(...)`
- New REST one-liner:
  - `createRestSyncEngine(...)`

### Why this was changed

- Make push/pull filtering explicit and predictable.
- Move app lifecycle orchestration out of core sync config.
- Reduce boilerplate in table registration and write flows.
- Keep backward compatibility while preparing a clean next major release.

### Action required

- Existing code continues to work.
- You can migrate incrementally by replacing legacy API calls with recommended equivalents below.
- New code should use the recommended API.

### Deprecated -> Replacement (quick map)

| Deprecated API | Replacement | Impact |
|---|---|---|
| `engine.sync(kinds: {...})` | `engine.sync(pushKinds: {...}, pullKinds: {...})` | low |
| `SyncConfig(pullOnStartup: ...)` | `SyncCoordinator(pullOnStartup: ...)` | medium |
| `SyncConfig(pushImmediately: ...)` | `SyncCoordinator(pushOnOutboxChanges: ...)` | medium |
| `SyncConfig(reconcileInterval: ...)` | `SyncCoordinator(autoInterval: ...)` | medium |
| `SyncConfig(lazyReconcileOnMiss: ...)` | Reserved for future API (keep explicit app-side behavior) | low |
| `SyncCoordinator(outboxPollInterval: ...)` | Removed need: coordinator now reacts to outbox streams | low |

### Legacy -> Recommended mapping

| Legacy API | Recommended API |
|---|---|
| `engine.sync(kinds: {'todos'})` | `engine.sync(pushKinds: {'todos'}, pullKinds: {'todos'})` |
| `SyncConfig(pullOnStartup: true)` | `SyncCoordinator(pullOnStartup: true)` |
| `SyncConfig(pushImmediately: true)` | `SyncCoordinator(pushOnOutboxChanges: true)` |
| `SyncConfig(reconcileInterval: d)` | `SyncCoordinator(autoInterval: d)` |
| `SyncConfig(lazyReconcileOnMiss: ...)` | Reserved for future API (keep behavior explicit in app code) |
| Manual `SyncableTable(...)` boilerplate | `db.todos.syncTable(...)` |
| Manual `changedFields` tracking only | `replaceAndEnqueueDiff(...)` or `ChangedFieldsDiff` |

### Behavioral note: `kinds`

In earlier versions, `kinds` effectively filtered pull only.

Since 0.2, legacy `kinds` is treated as a shared alias for both push and pull.  
Leaving `pushKinds` out does not push every kind: a call syncs the kinds it
names, so `sync(pullKinds: {'todos'})` pushes and pulls `todos` only. To pull
`todos` and push everything queued for this engine, name both sides:

```dart
await engine.sync(
  pushKinds: engine.kinds, // every kind this engine has a table for
  pullKinds: {'todos'},
);
```

Naming a kind the engine has no table for is an `ArgumentError`.

### Examples

#### 1) Sync filters

```dart
// Before (legacy):
await engine.sync(kinds: {'daily_feeling'});

// After (explicit):
await engine.sync(
  pushKinds: {'daily_feeling'},
  pullKinds: {'daily_feeling'},
);
```

#### 2) Startup and periodic sync

```dart
// Before (legacy flags in SyncConfig):
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [dailyFeelingSync],
  config: const SyncConfig(
    pullOnStartup: true,
    reconcileInterval: Duration(minutes: 5),
    pushImmediately: true,
  ),
);

// After:
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [dailyFeelingSync],
);

final coordinator = SyncCoordinator(
  engine: engine,
  pullOnStartup: true,
  autoInterval: const Duration(minutes: 5),
  pushOnOutboxChanges: true,
);

await coordinator.start();
```

#### 3) Table registration

```dart
// Before:
final dailyFeelingSync = SyncableTable<DailyFeeling>(
  kind: 'daily_feeling',
  table: db.dailyFeelings,
  fromJson: DailyFeeling.fromJson,
  toJson: (e) => e.toJson(),
  toInsertable: (e) => e.toInsertable(),
  getId: (e) => e.id,
  getUpdatedAt: (e) => e.updatedAt,
);

// After:
final dailyFeelingSync = db.dailyFeelings.syncTable(
  kind: 'daily_feeling',
  fromJson: DailyFeeling.fromJson,
  toJson: (e) => e.toJson(),
  toInsertable: (e) => e.toInsertable(),
  getId: (e) => e.id,
  getUpdatedAt: (e) => e.updatedAt,
);
```

#### 4) changedFields automation

```dart
// Before:
await writer.replaceAndEnqueue(
  updated,
  baseUpdatedAt: old.updatedAt,
  changedFields: {'mood', 'notes'},
);

// After:
await writer.replaceAndEnqueueDiff(
  before: old,
  after: updated,
  baseUpdatedAt: old.updatedAt,
);
```

#### 5) REST setup one-liner

```dart
// Before:
final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getToken()}',
);
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [dailyFeelingSync],
);

// After:
final engine = createRestSyncEngine(
  db: db,
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer ${await getToken()}',
  tables: [dailyFeelingSync],
);
```

### Deprecation timeline

- 0.2 kept backward compatibility (deprecated API remains available), and 0.3 keeps the same deprecated API (see [Not removed in 0.3](#not-removed-in-03)).
- No immediate major bump is required for introducing these deprecations.
- Deprecated API is planned for removal together in the next major release.
- Recommended release plan:
  1. Keep deprecated API during one full minor cycle.
  2. Announce removal window in changelog and README.
  3. Remove deprecated API in the next major.

---

## 1. Adding a New Synced Table

**Step 1.** Define the table with `SyncColumns`:

```dart
@UseRowClass(Note, generateInsertable: true)
class Notes extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get content => text()();
  @override
  Set<Column> get primaryKey => {id};
}
```

**Step 2.** Add to `@DriftDatabase(tables: [Todos, Notes])`.

**Step 3.** Increment `schemaVersion` and write the migration:

```dart
@override
int get schemaVersion => 2; // was 1

@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) async => await m.createAll(),
  onUpgrade: (m, from, to) async {
    if (from < 2) {
      // Safe: the 'notes' table is guaranteed to be in allTables,
      // since it was added to @DriftDatabase(tables: [..., Notes])
      await m.createTable(
        allTables.firstWhere((t) => t.actualTableName == 'notes'),
      );
    }
  },
);
```

**Step 4.** Register `SyncableTable<Note>` in `SyncEngine.tables`.

**Step 5.** `dart run build_runner build --delete-conflicting-outputs`.

The cursor for the new table will be `null` — pull will load all data from epoch automatically.

---

## 2. Adding Columns to an Existing Table

### Nullable Column

```dart
TextColumn get categoryId => text().nullable()(); // new
```

### Column with Default Value

```dart
IntColumn get priority => integer().withDefault(const Constant(0))();
```

### Migration

```dart
@override
int get schemaVersion => 3;

// in onUpgrade:
if (from < 3) {
  await m.addColumn(db.todos, db.todos.categoryId);
}
```

Update `fromJson`/`toJson` for the new field. After migration, call `fullResync()` to load the new field values for existing records.

---

## 3. Removing a Table from Sync

**Step 1.** Remove `SyncableTable` from `SyncEngine.tables`.

Operations of the removed kind that are still queued stay in the outbox. An
engine pushes only its own kinds, so nothing sends them any more, and a pending
count over every kind keeps counting them. Sync until the kind's queue is empty
before you remove its table, or give its edits up on purpose:
`await db.purgeOutboxOlderThan(DateTime.utc(9999), kinds: {'notes'});`.

**Option A — keep the table without sync:** data is preserved, the table remains in `@DriftDatabase.tables`.

**Option B — delete the table:**

```dart
if (from < 5) {
  await m.deleteTable('notes');
}
```

Remove from `@DriftDatabase.tables`, regenerate code.

**Optional:** clear cursor — `await db.resetAllCursors({'notes'})`.

---

## 4. Renaming Columns

SQLite supports `ALTER COLUMN RENAME` since version 3.25.0. Drift:

```dart
if (from < 6) {
  await m.renameColumn(db.todos, 'owner_id', db.todos.assigneeId);
}
```

### JSON Mapping

Server JSON may use the old name. Support both in `fromJson`:

```dart
assigneeId: (json['assignee_id'] ?? json['owner_id']) as String?,
```

In `toJson` — use the name the server expects. During the transition period you can send both:

```dart
'owner_id': assigneeId,     // old name
'assignee_id': assigneeId,  // new name
```

---

## 5. Migration Structure and `schemaVersion`

Each schema change increments `schemaVersion` by 1 and adds an `if (from < N)` block in `onUpgrade`:

```dart
@override
int get schemaVersion => 6;

@override
MigrationStrategy get migration => MigrationStrategy(
  onCreate: (m) async => await m.createAll(),
  onUpgrade: (m, from, to) async {
    // Version 2: adding sync to an existing app.
    // The three sync tables don't exist yet, because the include was added
    // along with this migration. For NEW installs they are created by
    // m.createAll() in onCreate. Without sync_outbox_meta the engine still
    // syncs, but no edit is folded, failures and unresolved conflicts are not
    // recorded, and watchOutboxEntries fails with "no such table".
    if (from < 2) {
      for (final name in ['sync_outbox', 'sync_outbox_meta', 'sync_cursors']) {
        await m.createTable(
          allTables.firstWhere((t) => t.actualTableName == name));
      }
      // The outbox indexes; harmless on a database that has them.
      await ensureSyncIndexes();
    }
    if (from < 3) {
      await m.createTable(
        allTables.firstWhere((t) => t.actualTableName == 'notes'));
    }
    if (from < 4) {
      await m.addColumn(db.todos, db.todos.categoryId);
    }
    if (from < 5) {
      await m.deleteTable('old_table');
    }
    if (from < 6) {
      await m.renameColumn(db.todos, 'owner_id', db.todos.assigneeId);
    }
  },
  beforeOpen: (details) async {
    await customStatement('PRAGMA journal_mode=WAL;');
  },
);
```

**Rules:**

- Never remove old `if (from < N)` blocks — a user may upgrade from any version.
- `onCreate` always calls `m.createAll()`.
- `beforeOpen` — for PRAGMAs and settings unrelated to migration.

### Outbox indexes (0.2.1)

0.2.1 adds three indexes to `sync_outbox` (see
[Database tables](database-tables.md#syncoutbox)). After upgrading, re-run
`build_runner` so your generated database lists them; `m.createAll()` then
creates them for new installations.

Existing installations need **no** migration step: `SyncEngine` creates the
indexes before its first sync, and they are declared `IF NOT EXISTS`, so it
does not matter who creates them first. Add a step only if you verify your
schema after migrations (`validateDatabaseSchema` from `drift_dev`), which
otherwise reports them as missing until the first sync has run:

```dart
if (from < 7) {
  await ensureSyncIndexes(); // from SyncDatabaseMixin; safe to repeat
}
```

---

## 6. When to Call fullResync After Migration

| Scenario | fullResync | clearData |
|---|---|---|
| Column added that is already populated on the server | yes | no |
| Changed `fromJson`/`toJson` mapping | yes | no |
| Server model changed | yes | no |
| Columns removed / significant structural change | yes | **yes** |
| New table added | no | — |
| Nullable column added, still empty on server | no | — |

`clearData: true` keeps the rows that still have operations queued: they show
this device's version until the operations are through. A table whose rows
cannot be picked out by id (`SyncableTable.entityIdColumn` is null) is cleared
whole, unsent edits included.

Example invocation:

```dart
@override
MigrationStrategy get migration => MigrationStrategy(
  // ...
  beforeOpen: (details) async {
    if (details.hadUpgrade && details.versionBefore != null) {
      _needsResyncAfterMigration = true;
      // Only an upgrade across the structural change clears the tables.
      _clearDataAfterMigration = details.versionBefore! < 5;
    }
  },
);

// After initialization:
if (_needsResyncAfterMigration) {
  await engine.fullResync(clearData: _clearDataAfterMigration);
}
```

---

## 7. Server Changes and Backward Compatibility

**Adding a field on the server:** a client without an update will not break — `fromJson` ignores unknown keys. After updating the client: add column, update `fromJson`, call `fullResync()`.

**Removing a field on the server:** make the field nullable in `fromJson` **before** removing it on the server. With `skipInvalidPulledRows` (the default), a row the old `fromJson` cannot read is skipped and reported as a `SyncErrorEvent`, and the cursor moves past it. Once the client reads it again, run `fullResync()` to fetch the rows it skipped.

**Renaming a field:** transition period — the server returns both names, the client checks both (`json['new'] ?? json['old']`).

### Deploy Order

1. **Server**: add new field / start returning both names.
2. **Client**: schema migration, update `fromJson`/`toJson`, `fullResync()`.
3. **Server**: remove old field after all clients have updated.

---

## 8. Testing Migrations

### Generating Version Schemas (Drift)

```bash
dart run drift_dev schema dump lib/database.dart drift_schemas/
dart run drift_dev schema generate drift_schemas/ test/generated_migrations/
```

### Migration Test

```dart
import 'package:drift_dev/api/migrations_native.dart';

void main() {
  late SchemaVerifier verifier;
  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('v1 -> v2', () async {
    final db = AppDatabase(await verifier.startAt(1));
    await verifier.migrateAndValidate(db, 2);
    await db.close();
  });

  test('v1 -> v3 (skipping version)', () async {
    final db = AppDatabase(await verifier.startAt(1));
    await verifier.migrateAndValidate(db, 3);
    await db.close();
  });
}
```

### fullResync After Migration Test

```dart
test('fullResync loads new field', () async {
  final transport = MockTransport();
  transport.pullResponses.add({
    'id': 'item-1',
    'title': 'Test',
    'category_id': 'cat-1',
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  });

  final engine = SyncEngine(db: db, transport: transport, tables: [todoSync]);
  await engine.fullResync(clearData: true);

  final items = await db.select(db.todos).get();
  expect(items.first.categoryId, 'cat-1');

  engine.dispose();
});
```

---

## Migration Checklist

- [ ] Table/column added in Dart code
- [ ] `schemaVersion` incremented
- [ ] `if (from < N)` block added to `onUpgrade`
- [ ] `fromJson` / `toJson` updated
- [ ] `SyncableTable` updated (if `kind` or fields changed)
- [ ] `build_runner build --delete-conflicting-outputs` executed
- [ ] Migration test written
- [ ] `fullResync()` scheduled (if required)
- [ ] Server is backward compatible
