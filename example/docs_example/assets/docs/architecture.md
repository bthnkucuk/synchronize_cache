---
sidebar_position: 13
---
# Architecture and Internals

## Architecture Overview

`offline_first_sync_drift` is built on the **orchestrator + specialized services** principle. The central `SyncEngine` class coordinates the entire sync process, delegating specific tasks to five internal services:

```
SyncEngine (orchestrator)
├── PushService       → sends local changes to the server
│   ├── OutboxService → manages the operation queue
│   └── ConflictService → resolves conflicts
├── PullService       → receives server changes
│   └── CursorService → manages pagination cursors
└── TransportAdapter  → network transport abstraction (implemented by the user)
```

Each service performs a single task and receives its dependencies through its constructor. `SyncEngine` creates them on first use (`late final` fields) and calls them in order. Besides the five above there are the service behind `getStuckOperations`, `retryStuckOperations` and `dropStuckOperations`, and the scheduler of the push after a write (`SyncConfig.pushOnEnqueue`).

### Sync Order

Each `sync()` call follows a **push-first** strategy:

1. **Push** — send the queued operations of the engine's kinds (`engine.kinds`), one per row per batch. Another engine's operations on the same database stay queued for it. The push stops after a batch in which something failed or a conflict stayed open.
2. **Pull** — receive all server changes since the last cursor

This ensures the server receives local changes before the client starts downloading new data, minimizing the number of conflicts.

---

## Outbox Pattern

### Why an Outbox Is Needed

The outbox (outgoing operation queue) solves three key problems:

- **Reliability**: operations are not lost on network interruption or app crash
- **Idempotency**: each operation has a unique `opId`, allowing the server to deduplicate repeated sends
- **Ordering**: operations are sent in the order they were queued; `ts` never goes backwards

### How Operations Are Stored

Operations are written to the `sync_outbox` table with the following columns:

| Column | Description |
|---------|----------|
| `op_id` | Operation UUID (primary key, idempotency) |
| `kind` | Entity type (`'todos'`, `'notes'`, etc.) |
| `entity_id` | Entity ID |
| `op` | Operation type: `'upsert'` or `'delete'` |
| `payload` | JSON data for upsert (null for delete) |
| `ts` | Place in the queue: the operation's local time in milliseconds UTC, or 1 ms past the latest queued one when the clock stepped back |
| `try_count` | Failed attempts the operation is to blame for |
| `base_updated_at` | The server version the edit was made on, in microseconds UTC (for conflict detection) |
| `changed_fields` | JSON list of changed fields (for autoPreserve strategy) |

Each operation may also have a row in `sync_outbox_meta` (`op_id`,
`last_tried_at`, `last_error`). `last_tried_at` is set when a push takes the
operation, and from then on no edit is folded into it; a meta row without it
marks an operation a `SyncWriter` queued that can still take one. `last_error`
holds the last failure, or `Unresolved conflict: …` with the server's row while
a conflict waits for a decision. The outbox has three indexes: `(kind, ts)`,
`(ts)` and `(kind, entity_id)`.

### Operation Types

Operations are represented as a sealed class `Op` with two subtypes:

```dart
sealed class Op {
  final String opId;          // UUID for idempotency
  final String kind;          // Entity type
  final String id;            // Entity ID
  final DateTime localTimestamp; // Creation time
}

class UpsertOp extends Op {
  final Map<String, Object?> payloadJson;  // Data to send
  final DateTime? baseUpdatedAt;           // null = new record
  final Set<String>? changedFields;        // For smart merge
}

class DeleteOp extends Op {
  final DateTime? baseUpdatedAt;           // For conflict detection
}
```

### Operation Lifecycle

```
User modifies data
        │
        ▼
   OutboxService.enqueue(op)
   ┌──────────────────────┐
   │   sync_outbox (DB)   │  ← operation saved, survives restart
   └──────────────────────┘
        │
        ▼ (on sync)
   OutboxService.take(limit: pageSize)
   ┌──────────────────────┐
   │   Batch of operations│  ← read from DB, ORDER BY ts
   └──────────────────────┘
        │
        ▼
   TransportAdapter.push(ops)
        │
   ┌────┼────────────┐
   │    │             │
   ▼    ▼             ▼
Success Conflict    Error
   │    │             │
   ▼    ▼             ▼
  ack  resolve     emit event
(delete) │      (keep in outbox)
        │
   ┌────┼────────┐
   │    │        │
   ▼    ▼        ▼
  ack  defer   skip/retry
```

---

## Push Flow (Detailed)

### Source Code: `PushService.pushAll()`

Push operates in a loop, processing operations in batches:

**Step 1: Read batch from outbox**

```dart
// Read and marked as taken in one transaction; stuck operations left out
final ops = await _outbox.take(
  limit: _config.pageSize, // default 500
  kinds: own,              // the engine's kinds
  maxTryCountExclusive: _config.maxOutboxTryCount,
);
if (ops.isEmpty) break; // all operations sent
```

One operation per row goes into a batch: the later operations of a row wait for
the next batch.

**Step 2: Send the batch**

The batch goes to `TransportAdapter.push(ops)` once. Only with
`SyncConfig(retryTransportErrorsInEngine: true)` does `_pushBatch()` repeat a
`push` that throws, backing off exponentially for up to `maxPushRetries`
attempts and then throwing `MaxRetriesExceededException`. It is off by default
because a transport that retries by itself, as `RestTransport` does, would
multiply the waits. The same backoff settings time the engine's own retry of a
failed push while `pushOnEnqueue` is on.

```dart
Future<BatchPushResult> _pushBatch(List<Op> ops) async {
  int attempt = 0;
  while (true) {
    try {
      attempt++;
      return await _transport.push(ops);
    } catch (e, st) {
      if (attempt >= _config.maxPushRetries) {
        throw MaxRetriesExceededException(...);
      }
      // Exponential backoff: min * multiplier^(attempt-1)
      // Capped at backoffMax
      final backoff = _config.backoffMin * pow(_config.backoffMultiplier, attempt - 1);
      final delay = backoff > _config.backoffMax ? _config.backoffMax : backoff;
      await Future.delayed(delay);
    }
  }
}
```

Backoff parameters (from `SyncConfig`, with `retryTransportErrorsInEngine: true`):
- `backoffMin`: 1 second
- `backoffMax`: 2 minutes
- `backoffMultiplier`: 2.0
- `maxPushRetries`: 5 attempts

**Step 3: Process results for each operation**

The server returns `BatchPushResult` with an individual result for each operation:

```dart
for (final opResult in result.results) {
  switch (opResult.result) {
    case PushSuccess():
      // Operation accepted by server
      successOpIds.add(opResult.opId);
      counters.pushed++;
      _events.add(OperationPushedEvent(...));

    case PushConflict():
      // Version conflict -- delegate to ConflictService
      counters.conflicts++;
      conflictOps[op] = conflict;

    case PushNotFound():
      if (op is DeleteOp) {
        // Already gone -- exactly what the delete wanted
        successOpIds.add(opResult.opId);
      } else {
        // The server has no such record and will not create it: a failed
        // operation (counted, stuck once the retry budget is used up)
        counters.errors++;
        _events.add(OperationFailedEvent(...));
      }

    case PushError():
      // Error -- keep in outbox for next attempt
      counters.errors++;
      _events.add(OperationFailedEvent(...));
  }
}
```

**Step 4: Settle the batch in one transaction**

The successful operations are acknowledged. The rows the server returned are
written into the local rows that have nothing else queued; a row with
operations still queued keeps this device's version, and those operations are
re-based onto the server's version and carry its row. Failures are recorded,
counted against the retry budget unless they are environmental. An answer the
app cannot read, or the database refuses, is not written back: its row keeps
what this device wrote, the operation is acknowledged all the same (the server
has it), and the answer is reported as a `SyncErrorEvent` and counted in
`errors`. The events are emitted after the commit.

**Step 5: Resolve conflicts one by one**

Each conflict is written down with its operation first (in
`sync_outbox_meta.last_error`, so that it survives a restart), then resolved,
and acknowledged as soon as it is resolved. A resolver that throws is an
`OperationFailedEvent`, counted like any other failure.

An unresolved conflict's operation stays for the next sync, and one that waits
for a decision is listed by `engine.getUnresolvedConflicts()` across restarts.
With `skipConflictingOps = true`, the operation of a conflict nobody can decide
(the `manual` strategy without a resolver) is removed instead, and its row
becomes the server's version, unless newer operations of the row are queued.

---

## Pull Flow (Detailed)

### Source Code: `PullService.pullKind()`

Pull retrieves data from the server page by page, using a cursor to track progress.

**Step 1: Get current cursor**

```dart
final cursor = await _cursorService.get(kind);
var since = cursor?.ts ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
var afterId = cursor?.lastId;
```

If the cursor is absent (first sync), `since` is set to epoch (1970-01-01), meaning all data will be loaded.

**Step 2: Page-by-page loading loop**

```dart
while (true) {
  final page = await _transport.pull(
    kind: kind,
    updatedSince: since,      // Filter by update time
    pageSize: _config.pageSize, // 500 by default
    pageToken: token,          // Next page token (from server)
    afterId: afterId,          // ID for timestamp collision resolution
    includeDeleted: true,      // Include soft-deleted records
  );

  if (page.items.isEmpty) {
    // Followed when it names a next page (up to 32 empty pages in a row,
    // never the same token twice); otherwise the pull ends here
  }
  // ... processing ...
}
```

An empty page ends the pull only when it names no next page. A server that
filters after paginating returns empty pages with a token, and the token is
followed.

**Step 3: Write data to local DB**

Each page is one transaction: its rows are upserted
(`insertAllOnConflictUpdate`) and the cursor moves past them. It is never
`INSERT OR REPLACE`, whose delete would cascade into child tables declared
`ON DELETE CASCADE`. Three kinds of rows are not written:

- a row with operations queued here keeps this device's version
  (`CacheUpdateEvent.waiting`);
- a tombstone of a row this device does not have is left out
  (`CacheUpdateEvent.unknownDeletes`);
- a row `fromJson` cannot read, or the database refuses — a constraint it
  breaks, a value drift's `withLength` refuses — is skipped and reported as a
  `SyncErrorEvent` — a `ParseException` or a `DatabaseException` — and counted
  in `PullStats.errors` (`skipInvalidPulledRows`);
- a page the database fails as a whole — a full disk, an I/O error — is not
  stored at all: the pull throws a `DatabaseException` that names SQLite's code
  (`SQLITE_FULL`), the cursor stays, and the next sync pulls the page again.

Tombstones of rows the device has are stored, with `deletedAt` populated.

**Step 4: Update cursor**

The cursor goes to the last row of the page that names both `updated_at` and
`id`, in the page's transaction (`parseServerTimestamp` reads a time without a
zone as UTC, and an integer as milliseconds since the epoch). A page of which
no row names both is reported as a `ParseException`: the cursor cannot move
past it.

```dart
await _cursorService.set(kind, Cursor(ts: nextSince, lastId: nextAfterId));
```

The cursor is updated **with each page**, which provides fault tolerance: on a connection drop, the next sync will continue from the last successful page.

**Step 5: Determine end of data**

```dart
token = page.nextPageToken;
if (token == null && page.items.length < _config.pageSize) {
  break; // Last page
}
```

Pagination ends when:
- The server did not return a `nextPageToken` **AND** the item count is less than `pageSize`
- Or a full page neither moved the cursor nor named a next page
- Or the server returned an empty page without a next page

---

## Conflict Resolution Flow

### Conflict Detection

A conflict occurs when the server returns `PushConflict` instead of `PushSuccess`. This means the data on the server changed after the client read it (optimistic locking via `baseUpdatedAt`).

`PushConflict` contains:
- `serverData` — current data on the server
- `serverTimestamp` — time of last server update
- `serverVersion` — version/ETag (optional)

### Resolution Strategies

The strategy is determined in priority order:
1. `TableConflictConfig.strategy` — for a specific table
2. `SyncConfig.conflictStrategy` — global (default `autoPreserve`)

No strategy is asked when there is nothing to decide. An upsert of a row the
server has not deleted, every changed field of which already holds the same
value there, is settled as `AcceptServer` with nothing sent
(`ConflictResolvedEvent.alreadyOnServer`); the version, `created_at`, the id and
`SyncConfig.stampFields` never count as differences. A delete of a row deleted
there too is settled the same way. A delete under `merge` or `autoPreserve`
keeps the server's row.

```dart
Future<ConflictResolution> _determineResolution(...) async {
  switch (strategy) {
    case ConflictStrategy.serverWins:
      return const AcceptServer();

    case ConflictStrategy.clientWins:
      return const AcceptClient();

    case ConflictStrategy.lastWriteWins:
      // TableConflictConfig.timestampField of both records when both carry
      // it, otherwise when the operation was queued against the server's
      // version
      final (local, server) =
          _lastWriteTimes(conflict, tableConfig?.timestampField);
      if (local.isAfter(server)) return const AcceptClient();
      return const AcceptServer();

    case ConflictStrategy.merge:
      final mergeFunc = tableConfig?.mergeFunction
          ?? _config.mergeFunction
          ?? ConflictUtils.defaultMerge;
      final merged = mergeFunc(conflict.localData, conflict.serverData);
      return AcceptMerged(merged);

    case ConflictStrategy.manual:
      final resolver = tableConfig?.resolver ?? _config.conflictResolver;
      if (resolver == null) return const DeferResolution();
      return resolver(conflict);

    case ConflictStrategy.autoPreserve:
      // Smart merge without data loss
      final mergeResult = ConflictUtils.preservingMerge(
        conflict.localData,
        conflict.serverData,
        changedFields: conflict.changedFields,
      );
      return AcceptMerged(mergeResult.data, mergeInfo: ...);
  }
}
```

### Applying the Resolution

After determining the strategy, `_applyResolution()` performs the specific action:

| Resolution | Action |
|-----------|----------|
| `AcceptServer` | Write the server's row into the local row via `insertOnConflictUpdate` — unless newer operations of the row are queued: the row keeps this device's version and they carry the server's row |
| `AcceptClient` | Write the operation again, based on the version of the record the conflict carried (`TransportAdapter.push`, a key of its own); `clientWins` forces it (`TransportAdapter.forcePush()`). The row the server returns is written the same way |
| `AcceptMerged` | Write the merged data, based on that version, then write the row the server returns (the merged data without one) the same way |
| `DeferResolution` | Defer resolution; operation remains in outbox |
| `DiscardOperation` | Remove operation from outbox and write the server's version into the local row (data loss by user decision) |

### A Resolution's Write, in Rounds

`AcceptClient` and `AcceptMerged` write their result based on the version the
`409` reported — the `updated_at` of the record it carried — under an
idempotency key of their own (`{opId}:resolve:{fingerprint}`). A server that
holds a newer record by then answers `409` with it, and `resolve()` runs
another round against that record: the strategy decides again, a resolver is
asked again. `maxConflictRetries` rounds at most (default 3), then the
conflict is left unresolved for the next sync:

```dart
for (var round = 1; ; round++) {
  final conflict = _conflictOf(op, reported);    // ConflictDetectedEvent
  final resolution = await _determineResolution(conflict, …);
  switch (await _applyResolution(op, conflict, resolution, …)) {
    case _Settled(:final result):
      return result;
    case _Superseded(:final newer) when round < rounds:
      reported = newer;                            // decide again against it
    case _Superseded():
      return unresolved;                           // ConflictUnresolvedEvent
  }
}
```

Forced (`forcePush`, retried on a conflict up to `maxConflictRetries` times,
`conflictRetryDelay` apart): `clientWins`, a record without a readable
`updated_at`, and a write the server answers with the very version it was
based on (it cannot match its own versions).

### autoPreserve: Smart Lossless Merge

The `autoPreserve` strategy (default) uses `ConflictUtils.preservingMerge()`:

1. System fields (`id`, `updatedAt`, `createdAt`, `deletedAt`) are taken from the server
2. If `changedFields` is specified — only changed fields are taken from local data
3. Local value != null, server value == null -> local value is used
4. Local value == null, server value != null -> the server value is kept, unless the field is in `changedFields`: then the null is a deliberate clear and wins
5. Lists are merged: the server's items, then the local items the server does not have (an object by its `id`, anything else by value)
6. Nested Maps are merged recursively
7. Primitives: local data takes priority (user made the change)

---

## Cursor-based Pagination

### Why Cursor Is Better Than Offset

Offset-based pagination is unreliable for sync:
- Inserting/deleting records during pagination shifts the offset
- Records can be skipped or duplicated

Cursor `(ts, lastId)` provides stable pagination:
- `ts` (DateTime) — timestamp of the last processed item
- `lastId` (String) — ID of the last processed item

### How the Cursor Works

```dart
class Cursor {
  final DateTime ts;      // Last item timestamp
  final String lastId;    // Last item ID
}
```

Request to server: "give me records updated after `ts`, and if `ts` is the same — with ID after `lastId`".

**First sync**: cursor = null, `since` = epoch (1970-01-01). All data is loaded.

**Subsequent syncs**: pull starts from the last cursor position, loading only changes.

### Why lastId Is Needed

Multiple records can have the same `updatedAt` (e.g., during bulk updates). Without `lastId`, records with the same timestamp would be loaded repeatedly. `lastId` serves as an additional discriminator for precise cursor positioning.

### Cursor Storage

Cursors are stored in the `sync_cursors` table:

| Column | Description |
|---------|----------|
| `kind` | Entity type (primary key) |
| `ts` | Timestamp of the last item, microseconds since the epoch, UTC (rows written before 0.2.2 hold milliseconds and are still read) |
| `last_id` | Last item ID |

Two rows are the engine's own: `__full_resync__` holds the time of the last full
resync, and `__full_resync_in_progress__` is there while one is under way; the
next sync that pulls continues it.

---

## Soft Delete

### Two Fields for Deletion

Synced tables have two fields for deletion (defined in `SyncColumns`):

```dart
mixin SyncColumns on Table implements SynchronizableTable {
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  DateTimeColumn get deletedAtLocal => dateTime().nullable()();
}
```

| Field | Set By | Purpose |
|------|-------------------|------------|
| `deletedAt` | Server | Server deletion marker, received during pull |
| `deletedAtLocal` | Client | Local deletion marker before syncing with server |

### Why Two Fields

Local deletions must be sent to the server. With a single field, it would be impossible to distinguish "deleted on server" from "deleted locally but not yet synced".

### Deletion Flow

```
User deletes a record locally
        │
        ▼
Set deletedAtLocal = DateTime.now()
        │
        ▼
OutboxService.enqueue(DeleteOp.create(...))
        │
        ▼ (on sync)
PushService → TransportAdapter.push()
        │
        ▼
Server sets deletedAt
        │
        ▼ (on pull)
PullService receives record with deletedAt != null
        │
        ▼
upsert into local DB
(now deletedAt is populated)
```

### During Pull

During pull, the records of a page are upserted into the local DB, tombstones
(`deletedAt != null`) included, with three exceptions: a row with operations
queued here keeps this device's version, a tombstone of a row this device never
had is left out (`CacheUpdateEvent.unknownDeletes`), and a row the app cannot
read is skipped and reported. `CacheUpdateEvent.deletes` counts the tombstones
written over a row the device had.

The app must filter records with `deletedAt != null` when displaying data to the user.

---

## Race Condition Protection

### Concurrent Sync

`SyncEngine` keeps one run under way per kind, with what it does, and one for a
full resync (`Map<String, _KindRun> _kindRuns`, `Future<SyncRunResult>?
_fullResyncFuture`):

- a `sync()` for a kind whose run does what it asks (a push while a push runs,
  a pull while a pull runs) joins that run and gets its result; one that asks
  for more waits for it and then runs the rest;
- different kinds run in parallel;
- a full resync waits for the per-kind runs under way before it pushes;
- a `sync()` that meets a full resync joins it, and afterwards runs what the
  resync no longer covers;
- `fullResync()` calls at the same time share one run.

See [Race Condition Protection](./sync-engine.md#race-condition-protection).

### Full Resync

A full resync runs when a `sync()` that pulls finds none recorded, finds the
last one older than `fullResyncInterval` (7 days by default, measured with
`SyncConfig.clock`), or finds one that was cut off. A last one stamped ahead of
the clock — while the clock ran ahead, set back since — counts as done now, and
is stamped so:

```dart
final now = _config.now();
final lastFullResync = await _lastFullResyncBy(now);
final needsFullResync =
    lastFullResync == null ||
    now.difference(lastFullResync) >= _config.fullResyncInterval ||
    await _cursorService.isFullResyncInProgress();
```

It waits for the per-kind runs under way, then:
1. pushes the queued operations of the engine's kinds;
2. in one transaction, resets the engine's cursors, deletes the synced rows when `clearData` is true (keeping rows with operations queued) and sets `__full_resync_in_progress__` — skipped when it continues a resync that was cut off;
3. pulls every kind from its cursor, each page with its cursor in one transaction — each kind on its own: one whose pull fails is reported (`SyncErrorEvent` with its kind) and the kinds after it are pulled all the same; the first failure is thrown once every kind had its turn, and the mark stays, so the next sync continues the resync — the kind that failed from where it stopped, the others from their cursors;
4. in one transaction, saves the time of the resync and removes the mark.

---

## Data Flows

### Local Data Write

```
┌─────────────┐
│ Application  │
│ modifies     │
│ data         │
└──────┬──────┘
       │
       ▼
┌──────────────┐     ┌──────────────────┐
│ Drift ORM    │────▶│ Local table       │
│ insert/update│     │ (todos, notes...) │
└──────────────┘     └──────────────────┘
       │
       ▼
┌──────────────────┐
│ OutboxService    │
│ .enqueue(Op)     │
└──────┬───────────┘
       │
       ▼
┌──────────────────┐
│ sync_outbox      │
│ (awaiting sync)  │
└──────────────────┘
```

### Sync Push

```
┌──────────────────┐
│ SyncEngine.sync()│
│ Phase: PUSH      │
└──────┬───────────┘
       │
       ▼
┌──────────────────┐     ┌──────────────────┐
│ PushService      │────▶│ OutboxService     │
│ .pushAll()       │     │ .take(limit: 500) │
└──────┬───────────┘     └──────────────────┘
       │
       ▼
┌──────────────────┐
│ TransportAdapter │
│ .push(ops)       │
└──────┬───────────┘
       │
  ┌────┼──────────┐
  │    │          │
  ▼    ▼          ▼
 OK  Conflict   Error
  │    │          │
  ▼    ▼          ▼
 ack  Conflict  event
      Service   (keep
  │    │        in outbox)
  │    ▼
  │  resolve()
  │    │
  │  ┌─┼───────────────────┐
  │  │ │                   │
  │  ▼ ▼                   ▼
  │ AcceptServer       AcceptClient
  │ (apply local)      (push on the 409's
  │                     version; clientWins:
  │                     forcePush)
  │                        │
  │                    AcceptMerged
  │                    (push merged on the
  │                     409's version)
  │                        │
  └────────────────────────┘
             │
             ▼
       OutboxService.ack()
       (remove from queue)
```

### Sync Pull

```
┌──────────────────┐
│ SyncEngine.sync()│
│ Phase: PULL      │
└──────┬───────────┘
       │
       ▼
┌──────────────────┐     ┌──────────────────┐
│ PullService      │────▶│ CursorService    │
│ .pullKinds()     │     │ .get(kind)       │
└──────┬───────────┘     └──────────────────┘
       │                  Cursor(ts, lastId)
       │                  or null (first sync)
       ▼
┌──────────────────────────────────────┐
│ Loop over pages:                     │
│                                      │
│  TransportAdapter.pull(              │
│    kind, updatedSince, pageSize,     │
│    pageToken, afterId, includeDeleted│
│  )                                   │
│           │                          │
│           ▼                          │
│  one transaction: upsert the page    │
│           │                          │
│           ▼                          │
│  CursorService.set(kind, newCursor)  │
│           │                          │
│           ▼                          │
│  More pages? ──── Yes ─── ▲         │
│           │                          │
│          No                          │
└──────────┬───────────────────────────┘
           │
           ▼
     return totalPulled
```

### Conflict Resolution

```
┌──────────────────┐
│ PushConflict     │
│ (from server)    │
└──────┬───────────┘
       │
       ▼
┌──────────────────┐
│ ConflictService  │
│ .resolve(op,     │
│  serverConflict) │
└──────┬───────────┘
       │
       ▼
  Create Conflict {
    localData, serverData,
    localTimestamp, serverTimestamp,
    changedFields, serverVersion
  }
       │
       ▼
  emit ConflictDetectedEvent
       │
       ▼
  nothing to decide? (the server has
  the change already) ──► AcceptServer,
  nothing sent, alreadyOnServer
       │ no
       ▼
  _determineResolution()
       │
  ┌────┴────────────────────────────────┐
  │                                     │
  ▼                                     ▼
serverWins/clientWins/           merge/autoPreserve/
lastWriteWins                    manual
  │                                     │
  ▼                                     ▼
AcceptServer/                    AcceptMerged/
AcceptClient                     DeferResolution/
                                 DiscardOperation
       │
       ▼
  _applyResolution()
       │
  ┌────┼────────────────┬──────────────┐
  │    │                │              │
  ▼    ▼                ▼              ▼
Accept  Accept        Accept         Defer/
Server  Client        Merged         Discard
  │      │              │              │
  ▼      ▼              ▼              ▼
apply  push on the  push merged     Defer: keep;
server  version     on the version  Discard: remove
data   (newer: re-  (newer: re-     from outbox, apply
(local  solve)      solve)          server data
 DB)     │            ▼
  │      │         update
  │      │         local DB
  │      │            │
  ▼      ▼            ▼
  emit ConflictResolvedEvent
```

---

## Service Dependencies

### Dependency Graph

```
SyncEngine
  │
  ├─── OutboxService(db: SyncDatabaseMixin)
  │
  ├─── CursorService(db: SyncDatabaseMixin)
  │
  ├─── ConflictService(
  │        db, transport, tables,
  │        config, tableConflictConfigs, events
  │    )
  │
  ├─── PushService(
  │        db, outbox: OutboxService,
  │        transport, conflictService,
  │        tables, config, events
  │    )
  │
  ├─── PullService(
  │        db, transport, tables,
  │        cursorService: CursorService,
  │        config, events
  │    )
  │
  └─── StuckOperationsService(
           db, outbox: OutboxService,
           transport, tables, config, events
       )
```

### Initialization Order

The services are `late final` fields of `SyncEngine`, created on first use, so
their order follows from what each one needs: `OutboxService` and
`CursorService` need only the database, `ConflictService` the database, the
transport and the tables, `PushService` the outbox and the conflict service,
`PullService` the cursor service. The constructor itself only checks the
tables and the `owner` and starts listening to the outbox for the push after a
write; the database type needs no check at run time — `SyncEngine<DB extends
SyncDatabaseMixin>` takes no other.

### Shared Dependencies

All services share:
- `StreamController<SyncEvent> _events` — a single event stream
- `SyncConfig _config` — configuration
- `TransportAdapter _transport` — network transport

### Lifecycle

```dart
// Creation
final engine = SyncEngine(db: database, transport: transport, tables: [...]);

// Usage
await engine.sync();
engine.startAuto(interval: Duration(minutes: 5));

// Resource cleanup
engine.dispose();
```

`dispose()` stops auto-sync, cancels the pushes waiting for their debounce and the scheduled retries, removes the engine's listener from the database's outbox, and closes the event stream. A sync under way finishes quietly. Always call `dispose()` when done with the engine; afterwards `sync()`, `startAuto()` and the like throw a `StateError`.
