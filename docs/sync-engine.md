---
sidebar_position: 3
---
# SyncEngine: Lifecycle and Services

## Overview

`SyncEngine` is the central class of the library that orchestrates the entire synchronization process between a local database (Drift) and a remote server. It manages:

- Pushing local changes from the outbox to the server (push)
- Fetching remote changes with cursor-based pagination (pull)
- Conflict resolution with multiple strategies
- Automatic background synchronization
- Periodic full resynchronization

---

## Lifecycle

```
Creation ──► Service initialization ──► startAuto() ──► Sync cycles ──► dispose()
     │                                       │                │
     │                                       │      ┌────────┤────────────┐
     │                                       │      │        │            │
     ▼                                       ▼      ▼        ▼            ▼
 new SyncEngine(                      Timer.periodic   sync()  sync()   fullResync()
   db, transport,                      triggers          │        │           │
   tables, config                      sync() on         │        │           │
 )                                     interval           │        │           │
                                                          ▼        ▼           ▼
                                                     push ──► pull      push ──► reset
                                                                        cursors ──► pull
```

**State diagram:**

```
          ┌──────────┐
          │ Created  │
          └────┬─────┘
               │ constructor: checks tables and owner, listens to the outbox
               ▼
          ┌──────────┐    startAuto()    ┌─────────────────┐
          │  Ready   │ ───────────────► │  Auto-sync       │
          └────┬─────┘ ◄─────────────── └────────┬────────┘
               │         stopAuto()              │
               │                          Timer.periodic → sync()
               │ sync() / fullResync()           │
               ▼                                 ▼
          ┌──────────┐                   ┌──────────────┐
          │ Syncing  │                   │  Syncing     │
          │ (manual) │                   │  (auto)      │
          └────┬─────┘                   └──────┬───────┘
               │                                │
               │ dispose()                      │ dispose()
               ▼                                ▼
          ┌──────────┐
          │ Disposed │  stopAuto(), timers cancelled, listener removed, _events.close()
          └──────────┘
```

---

## Creation and Initialization

### Constructor Parameters

```dart
// class SyncEngine<DB extends SyncDatabaseMixin>
SyncEngine({
  required DB db,                                    // Drift database with SyncDatabaseMixin
  required TransportAdapter transport,               // Adapter for network requests
  required List<SyncableTable<dynamic>> tables,      // List of syncable tables
  SyncConfig config = const SyncConfig(),            // Sync configuration
  Map<String, TableConflictConfig>? tableConflictConfigs,  // Per-table conflict settings
  String? owner,                                     // The user the database is synced for; null checks nothing
})
```

`DB` is a database `with SyncDatabaseMixin`: one without it does not compile.
(Before 0.3 it compiled, and the constructor threw an `ArgumentError`.) `owner`
is the owner check of [Users](#users).

When creating a `SyncEngine`, the constructor:

1. Creates a `Map<String, SyncableTable>` from the table list, keyed by `kind`; an empty or repeated `kind` is an `ArgumentError`
2. Refuses an empty `owner` with an `ArgumentError`, before anything else is set up
3. Starts listening to the database's outbox (`addOutboxCommittedListener`) for the push after a write; `dispose()` stops it

It reads nothing from the database: the owner is claimed by the first call that
sends or changes something, and the outbox indexes are created by the first
sync.

The internal services are created on first use:
   - `OutboxService` — manages the outgoing operations queue
   - `CursorService` — manages sync cursors
   - `ConflictService` — handles conflict resolution
   - `PushService` — pushes changes to the server
   - `PullService` — pulls changes from the server
   - the service behind `getStuckOperations`, `retryStuckOperations` and `dropStuckOperations`

### Initialization Order

```dart
// 1. Create the database (Drift)
final db = AppDatabase(NativeDatabase.createInBackground(dbFile));

// 2. Implement the transport
final transport = MyRestTransport(baseUrl: 'https://api.example.com');

// 3. Define syncable tables
final tables = [
  SyncableTable<Todo>(
    kind: 'todos',
    table: db.todos,
    fromJson: Todo.fromJson,
    toJson: (t) => t.toJson(),
    toInsertable: (t) => t.toInsertable(),
  ),
];

// 4. Create SyncEngine
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: tables,
  config: const SyncConfig(
    pageSize: 500,
    fullResyncInterval: Duration(days: 7),
  ),
);

// 5. Start auto-sync
engine.startAuto(interval: Duration(minutes: 5));
```

### What Happens on the First Sync

On the first call to `sync()` that pulls (a push-only call, such as `pullKinds: const {}` or the push after a write, leaves it to the next one that does):

1. `CursorService.getLastFullResync()` returns `null`: no full resync is recorded
2. A full resync runs instead of the incremental sync: `FullResyncStarted(FullResyncReason.scheduled)`, one run of every kind
3. It pushes what is queued, resets the cursors (there are none anyway) and pulls every kind from the epoch (1970-01-01 UTC) — all data is downloaded from the server
4. After completion, the time of the resync is saved (read from `SyncConfig.clock`)

---

## Manual Synchronization

### `sync()` — Full push + pull Cycle

```dart
Future<SyncStats> sync({
  Set<String>? pushKinds,
  Set<String>? pullKinds,
  SyncTrigger trigger = SyncTrigger.manual,
  @Deprecated('Use pushKinds/pullKinds') Set<String>? kinds,
})

Future<SyncRunResult> syncRun({ /* the same */ })
```

Performs a synchronization cycle and returns `SyncStats`; `syncRun()` returns
the whole `SyncRunResult` — push and pull counts, the kinds, how long it took,
how many operations are stuck and the first error it met.

**Without parameters — sync all tables:**

```dart
final stats = await engine.sync();
print('Pushed: ${stats.pushed}, pulled: ${stats.pulled}');
print('Conflicts: ${stats.conflicts}, resolved: ${stats.conflictsResolved}');
```

**Selective sync — push and pull filtered on their own:**

```dart
// Push and pull only todos
await engine.sync(pushKinds: {'todos'}, pullKinds: {'todos'});

// Push everything queued, pull todos and projects
await engine.sync(pushKinds: engine.kinds, pullKinds: {'todos', 'projects'});

// Push only: a "send now" — never sets off a full resync
await engine.sync(pullKinds: const {});
```

A call syncs the kinds it names in `pushKinds` and `pullKinds` — every kind of
the engine (`engine.kinds`, the kinds of its tables) when it names none. For
each of those kinds, a `null` set means that phase runs and an empty set that it
does not: `sync(pullKinds: {'todos'})` pushes and pulls `todos` only, and
`sync(pullKinds: const {})` pushes every kind. Naming a kind the engine has no
table for is an `ArgumentError` — see [Several Engines on One Database](#several-engines-on-one-database).
The deprecated `kinds` applies the same filter to both phases.

**`trigger`** says what started the run: `manual` (the default), `auto`
(the timer of `startAuto`), `enqueue` (the debounced push after a write,
`SyncConfig.pushOnEnqueue`), `wake` (a wake from the server — what the wake
listener passes) or `retry` (a retry the engine scheduled after a failed
push). It comes back on `SyncRunStarted` and `SyncCompleted`, so a log or a
status line can tell a sync the user asked for from one the engine started.

### Runs, and Which Ones Are Joined

A sync of several kinds is one **run per kind**, and every run is announced:
`SyncRunStarted(runId, kinds, push, pull, trigger)` when it starts,
`SyncCompleted` with the same `runId` and fields when it ends. When it fails, a
`SyncErrorEvent` with that `runId` and its `kind` comes instead — for a full
resync of several kinds the kind it was pulling, or null when its push failed.
(`SyncStarted` is still emitted per phase inside a run.) A full resync is one
run of every kind.

A call for a kind that has a run under way **joins it when the run does what
the call asks** — a push while a push runs, a pull while a pull runs — and gets
its result. When the run does less (the debounced push after a write is under
way and a wake asks for a pull), the call waits for it and then runs what it
did not cover: the pull is never lost to a push-only run. Different kinds run
in parallel. See [Race Condition Protection](#race-condition-protection).

A call that meets a **full resync** joins it too — no pull beside the resync's
pages. What the resync has already done when the call arrives it does not do
again for it, though: after its push, a write queued since is not in it; once
it has begun a kind's pull, a change made meanwhile may have missed the page
that would have carried it. So such a call waits for the resync and then runs
that part — the push of its kinds, the pull of the kinds the resync had begun.
It used to be joined and dropped: the write waited for the next sync, the change
a wake announced for the next change of its kind.

### What Happens Inside `sync()`

```
sync(pushKinds, pullKinds, trigger)
  │
  ├─ With an owner: the database is claimed for it, or checked (once per engine)
  │   another user's ──► DatabaseOwnerException, nothing sent
  │
  ├─ Check: is a full resync due? (only when the call pulls)
  │   lastFullResync == null ──► yes ──► full resync (one run of every kind)
  │   now - lastFullResync >= fullResyncInterval ──► yes ──► full resync
  │   an interrupted resync (the in-progress mark) ──► yes ──► it is continued
  │
  └─ For each kind, a run — joined or new (see above):
      │
      ├─ SyncRunStarted(runId, kinds: {kind}, push, pull, trigger)
      │
      ├─ PUSH phase (SyncStarted(SyncPhase.push))
      │   ├─ read a page of the outbox and mark it taken, in one transaction
      │   ├─ transport.push(first operation of every row)
      │   ├─ successes: acknowledged; the server rows written back into the
      │   │  rows with nothing else queued; the operations queued behind them
      │   │  re-based onto those rows — in one transaction
      │   ├─ conflicts: resolved one by one (conflictService.resolve())
      │   └─ loop until the outbox is empty or something failed
      │
      ├─ PULL phase (SyncStarted(SyncPhase.pull))
      │   ├─ cursorService.get(kind) — get current cursor
      │   ├─ transport.pull(kind, updatedSince, pageSize)
      │   ├─ upsert the page into the local table — except the rows with
      │   │  operations queued here — and cursorService.set(kind, newCursor),
      │   │  in one transaction
      │   └─ loop while nextPageToken exists or items.length == pageSize
      │
      └─ SyncCompleted(took, at, stats, runId, …)
```

### What a Row Shows

A row with operations queued shows **this device's version**. The push's
write-back, the pull, the resolution of an earlier operation's conflict and the
clean slate of `fullResync(clearData: true)` leave it as it is; the write-back
of its last operation — the server's answer to it — makes it the server's,
`updated_at` and all. So after a push:

| The row | What it shows |
|---|---|
| Nothing else of it queued | The server's answer: its version, and whatever the server computed |
| An edit made while the pushed one was on its way | That edit, until it is pushed too — in the same `sync()`, when nothing fails |
| A delete queued behind an upsert (created or edited, then deleted before a push) | Still deleted here; the `DELETE` goes out on the version the upsert produced |
| Its operation failed, is stuck, or waits for a conflict decision | This device's version — a pull does not write over it either |

The operations queued behind a pushed one still carry the server's answer: they
are re-based onto its version, and an upsert that names its `changedFields` takes
the server's row with its own fields laid over it.

A pulled version of a row with changes waiting is not stored, and the cursor
moves past it; `CacheUpdateEvent.waiting` counts such rows. The queued operation
is still based on the version it was made on, so its push meets the newer one as
the conflict it is, and the resolution writes the outcome — `DiscardOperation`
included, which leaves the row as the server has it. Giving up on operations by
hand (`outbox.ack`, `purgeOlderThan`) gives that up too: the row keeps this
device's version and looks synced. `dropStuckOperations()` restores it from the
server.

Before this rule the answer to a push was written over every row: a todo
created and deleted before a push came back, "synced", after a push-only sync
(the `DELETE`'s `204` writes nothing back), and an edit made while its row was
in flight reverted on screen for a round trip.

## Automatic Synchronization

### `startAuto()` — Periodic Sync

```dart
void startAuto({Duration interval = const Duration(minutes: 5)})
```

Starts a `Timer.periodic` that calls `sync()` at the specified interval.

```dart
// Sync every 5 minutes (default)
engine.startAuto();

// Sync every 30 seconds
engine.startAuto(interval: Duration(seconds: 30));

// Sync once an hour
engine.startAuto(interval: Duration(hours: 1));
```

> Calling `startAuto()` automatically cancels the previous timer (calls `stopAuto()` internally).

A tick that fails — the device is offline, the server is down — reports itself
on `engine.events` (`SyncErrorEvent`, `OperationFailedEvent`) like any other
sync. Nothing is thrown at you: there is no caller to catch it.

### `stopAuto()` — Stop Periodic Sync

```dart
void stopAuto()
```

Cancels the current automatic sync timer.

```dart
// Stop auto-sync
engine.stopAuto();
```

### When to Use Auto vs Manual

| Scenario | Recommendation |
|----------|---------------|
| Background app sync | `startAuto(interval: Duration(minutes: 5))` |
| After user action | `sync()` for immediate sync |
| Only specific tables | `sync(pushKinds: {'todos'}, pullKinds: {'todos'})` |
| Push right after every write | `SyncConfig(pushOnEnqueue: true)` — see below |
| On network recovery | `sync()` manual call |
| On app launch | `sync()` once + `startAuto()` for background |

### Push Right After Every Write: `pushOnEnqueue`

With `SyncConfig(pushOnEnqueue: true)` every write made through `SyncWriter`
schedules a push of its kind after `enqueuePushDebounce` (250 ms); every
further write of that kind restarts the wait, so a burst of writes is one
push. `engine.setPushOnEnqueue(bool)` turns it on or off while the app runs —
a "send right after every change" switch — without building a new engine;
off, the pushes waiting for their debounce are cancelled too.
`engine.pushOnEnqueue` says which it is.

Writes that keep coming less than the debounce apart — a sensor, an import,
a note saved at every keystroke — push nothing until they stop. To bound that,
set `enqueuePushMaxWait`: the first write of a burst sets a deadline the writes
after it do not move, and the push goes out at the debounce or at the deadline,
whichever comes first. With `enqueuePushMaxWait: Duration(milliseconds: 500)`
a stream of writes 2 ms apart is pushed every half second while it lasts;
without it (the default) it is pushed once, a debounce after its last write.

While it is on, a push that fails for a reason that is not the operations'
own — no connection, a timeout, expired credentials, a server that is down —
is **tried again by the engine itself**: after `backoffMin` (1 s), each further
failure in a row waiting `backoffMultiplier` (2×) longer, up to `backoffMax`
(2 min). A server that answered `429` or `5xx` with `Retry-After` is not asked
again before that: the retry waits for the longer of the backoff and the
server's wait (`TransportException.retryAfter`, which `RestTransport` fills in).
Those runs carry `SyncTrigger.retry`, and `OutboxEntry.nextAttemptAt`
says when the next one is. `setPushOnEnqueue(false)` drops the scheduled
retries, as `dispose()` does. A run that gets through drops the retry; so does a
failure a retry does not fix — the server turned an operation down (it counts
against its retry budget, see below), or a conflict waits for a decision.

The push after a write follows the engine's own kinds: the engine listens to
what `SyncWriter` queues (`SyncDatabaseMixin.addOutboxCommittedListener`) and
schedules a push only for a kind it has a table for. `db.onOutboxCommitted`,
the single hook it used before, is deprecated: every engine made over a
database took it over, and the engine made first stopped pushing after a
write, silently.

### Several Engines on One Database

An engine sends **its own kinds**: those of its tables, `engine.kinds`. A
second engine on the same database — one kind with a transport of its own,
such as a batch transport for many small rows — queues its operations in the
same outbox, and each engine leaves the other's alone:

- `sync()` and `syncRun()` push and pull the engine's kinds; `pushKinds`,
  `pullKinds` and the deprecated `kinds` may only name them — another kind is
  an `ArgumentError`, not a filter that matches nothing.
- A full resync pushes the engine's kinds. It used to push every operation in
  the outbox: the docs app's session engine sent the readings of its batch
  engine as plain `PUT /readings/<id>`, which the server refused (QA N17).
- The push after a write (`pushOnEnqueue`) and the retries it schedules are
  the engine's kinds only; each engine listens to the database on its own and
  stops when it is disposed, so making the second engine takes nothing from
  the first.
- `resumeConflicts()`, `getStuckOperations()`, `retryStuckOperations()` and
  `dropStuckOperations()` act on the engine's kinds — dropping another
  engine's stuck operations used to acknowledge them without restoring their
  rows, since this engine has no table for them — and so do
  `PushService.pushAll` and the run's `stuckOpsCount`.
- The views of the outbox — `getOutboxEntries`, `watchOutboxEntries`,
  `watchPendingPushCount`, `getUnresolvedConflicts` — read the database's
  outbox: every engine's operations, unless `kinds` narrows them.
  `SyncCoordinator(pushOnOutboxChanges: true)` follows the engine's kinds.

What the engines share is the database's bookkeeping of a **full resync**:
the time of the last one and the mark of one under way are rows of
`sync_cursors`, not of an engine. A second engine that pulls would run into
the first one's gate — and its full resync of one kind would stand for the
whole database. An engine pulls only its own kinds, so this fits a kind that
is only ever sent, such as readings uploaded in batches: give that engine work
that only pushes (`sync(pullKinds: const {})`) and leave the resyncs to the
other one. A kind that must be pulled too needs its own engine to pull it,
sharing the resync bookkeeping, or a database of its own (see
[Troubleshooting §10](./troubleshooting.md)).

---

## Full Resync

### `fullResync()` — Full Resynchronization

```dart
Future<SyncStats> fullResync({bool clearData = false})
Future<SyncRunResult> fullResyncRun({bool clearData = false})
```

Pushes the engine's queued operations, resets its cursors and reloads every
kind from the server; a resync that was cut off continues instead (see
[Interrupted and Push-only](#interrupted-and-push-only)). `fullResyncRun()`
answers with the run's `SyncRunResult` — counts, kinds, duration, stuck
operations and the first error — instead of the stats alone.

> **Important:** `fullResync()` does **not accept** a `kinds` parameter — it always resynchronizes **all** registered tables. For selective sync, use `sync(pushKinds: {'todos'}, pullKinds: {'todos'})`.

### The `clearData` Parameter

The push that starts it sends the engine's own kinds — another engine's
operations on the same database stay queued for it (see
[Several Engines on One Database](#several-engines-on-one-database)).

- **`false` (default)** — Local data remains. The cursors are reset, unless an interrupted resync is continued from the cursors it reached. The pull upserts what it gets over the existing rows (`insertOnConflictUpdate`) and leaves the rows with operations queued as they are. This is the safe mode that does not lose data.

- **`true`** — Deletes the synced rows of every table, then reloads everything from the server: a clean start. A row with operations queued here is kept, and shows this device's version until they are through; a table without `SyncableTable.entityIdColumn` is cleared whole. It always starts over, also after an interrupted resync.

```dart
// Soft resync: data remains, cursors are reset
final stats = await engine.fullResync();

// Hard resync: full wipe and reload
final stats = await engine.fullResync(clearData: true);
```

A `fullResync()` that meets a full resync under way (the scheduled one, say)
joins it and gets its result, whatever its own `clearData`: nothing is cleared
for it. Call it again once that one is over for the clean slate.

### What Happens Inside `fullResync()`

```
fullResync()
  │
  ├─ SyncRunStarted(runId, every kind, push, pull, trigger)
  ├─ waits for the per-kind runs under way
  ├─ FullResyncStarted(reason: manual | scheduled)
  │
  ├─ PUSH: send the operations of the engine's kinds from the outbox
  │   (to avoid losing local changes)
  │
  ├─ unless it continues an interrupted resync (clearData false):
  │   one transaction — cursorService.resetAll(allKinds),
  │   the synced rows deleted if clearData (rows with operations queued kept),
  │   and the in-progress mark set
  │
  ├─ PULL: every kind from its cursor — epoch(0) after a reset, else where
  │   the interrupted resync got to (each page with its cursor, in one
  │   transaction). Each kind on its own: one whose pull fails is reported
  │   (SyncErrorEvent with its kind) and the kinds after it are pulled all
  │   the same; the first failure is thrown once every kind had its turn
  │   ── the mark stays, the steps below are skipped
  │
  ├─ one transaction: cursorService.setLastFullResync(config.now())
  │   and the in-progress mark removed
  │
  └─ SyncCompleted(took, at, stats)
```

### Interrupted and Push-only

A full resync can be hundreds of requests. Every page it stores moves that
kind's cursor, and a marker (`CursorKinds.fullResyncInProgress`) records that
it is under way — so when it is cut off (connection lost, app closed), the
next sync **continues** from the cursors it reached instead of starting over.
An interrupted resync is always due, whenever the last complete one was: the
next sync that pulls finishes it and removes the marker.

A kind whose pull fails does not stop the others. A kind the server does not
have yet (the app shipped first), or a list that answers `403` or `5xx` for a
while, is reported (`SyncErrorEvent` with its `kind`), the kinds after it are
pulled all the same, and the full resync then throws the first failure. The
marker stays, so the next sync continues the resync: the kind that failed from
where it stopped, the others from their cursors — not from zero again. While
the kind keeps failing every sync is that resync (`FullResyncStarted` each
time), and the other kinds keep arriving. It used to stop at the first failure:
every kind after it was left unsynced — on a new device's first sync, and from
the weekly full resync on at every sync, for as long as the kind failed.
`fullResync(clearData: true)` always starts from scratch: it is an explicit
request for a clean slate.

The periodic check only runs for a sync that pulls. `sync(pushKinds: {...},
pullKinds: {})` — a "send now", the debounced push after a local write —
never sets off a full resync; the next sync that pulls does. This includes a
database's very first sync.

### Rows the App Cannot Read

A pulled row that `fromJson` cannot parse, or that the database rejects, is
skipped and reported as a `SyncErrorEvent` naming its kind and id — a
`ParseException` ("… could not be read") for the first, a `DatabaseException`
("… could not be stored") for the second — and counted in `SyncStats.errors`
and `PullStats.errors`; the rest of the page is stored and the cursor moves
on. Without this a single bad row on the server would stop the kind from
syncing: the cursor could never get past it. The same goes for a page item
that is not a JSON object at all, and for a row without `updated_at` or `id`
at the end of a page: the cursor goes to the last row that names both. A page
of which no row names both — or names a version the engine cannot read: it
reads an ISO-8601 string, and an integer as milliseconds since the epoch — is
reported as a `ParseException` (on `events`, with the kind): the cursor cannot
move past it, and the next pull asks for the same rows again. Set
`SyncConfig(skipInvalidPulledRows: false)` while developing, when such a row
means your model is wrong.

Only a row the database refuses — a constraint it breaks, a value drift's
`withLength` refuses — is skipped that way. A page the database fails as a
whole (a full disk, an I/O error) is not stored at all: the pull throws a
`DatabaseException` that names SQLite's code (`SQLITE_FULL`), and the cursor
stays before the page.

### `fullResyncInterval` in SyncConfig

```dart
const SyncConfig(
  fullResyncInterval: Duration(days: 7),  // default
)
```

This interval determines how often automatic full resynchronization is performed. On each `sync()` that pulls (a push-only call never starts one):

1. `getLastFullResync()` is checked against `SyncConfig.clock`
2. If it is `null`, more than `fullResyncInterval` ago, or a full resync was cut off (`__full_resync_in_progress__`), a full resync runs instead of the incremental sync
3. Event reason: `FullResyncReason.scheduled`

```dart
// Full resync once a day
const SyncConfig(fullResyncInterval: Duration(days: 1))

// Full resync once a month
const SyncConfig(fullResyncInterval: Duration(days: 30))
```

---

## OutboxService (`engine.outbox`)

Service for managing the outgoing operations queue. Each local data modification is added to the outbox as an `Op` and waits to be sent to the server.

### `enqueue(Op op)` — Add an Operation to the Queue

```dart
Future<void> enqueue(Op op)
```

Adds an operation (upsert or delete) to the `sync_outbox` table. Uses `insertOnConflictUpdate` — re-enqueuing with the same `opId` updates the existing record. It is an operation of its own: `enqueue` never folds it into a queued one (a `SyncWriter` does, see below), and it does not tell the engine to push (`pushOnEnqueue` hears of a writer's writes only).

The queue is sent in the order operations were queued, whatever the device clock did: an operation stamped earlier than the latest one queued (after an NTP correction, or a time zone fixed by hand) is stored one millisecond after it, so `ts` never goes backwards.

```dart
// Upsert operation
await engine.outbox.enqueue(
  UpsertOp.create(
    kind: 'todos',
    id: todo.id,
    localTimestamp: DateTime.now(),
    payloadJson: todo.toJson(),
    baseUpdatedAt: todo.updatedAt, // null for a new record
    changedFields: {'title', 'done'}, // null = all fields
  ),
);

// Delete operation
await engine.outbox.enqueue(
  DeleteOp.create(
    kind: 'todos',
    id: todo.id,
    localTimestamp: DateTime.now(),
    baseUpdatedAt: todo.updatedAt,
  ),
);
```

`enqueue` never folds one operation into another: every call is an operation
and a request. `SyncWriter` — `insertAndEnqueue`, `replaceAndEnqueue`,
`writeAndEnqueueOp`, `replaceAndEnqueueDiff`, the repository and the
one-liner helpers — queues through `enqueueCoalescing` instead; see the next
section.

### Coalescing: Edits of One Row Are One Operation

Toggling a todo twice used to queue two operations and send two requests. A
`SyncWriter` now folds an edit into the operation already queued for the same
row (`SyncDatabaseMixin.enqueueCoalescing`, `OutboxService.enqueueCoalescing`)
when that operation is an upsert **no push has taken yet**:

| What the queued operation keeps | What it takes from the new edit |
|---|---|
| its `opId` (the idempotency key) | the row: `payload` is the new edit's row … |
| its place in the queue (`ts`) | … except the fields the queued edit changed and the new one does not, which keep the queued values |
| its `baseUpdatedAt` — conflict detection stays on the version the first edit was made on | `changedFields`: the union of both (null, meaning every field, if either names none) |

The exception in the second row matters when the local row was written over
between the two edits — by the app itself, or by another tab or process of it;
the engine no longer writes over a row with operations queued (see
[What a Row Shows](#what-a-row-shows)). The new edit's row then no longer
carries the queued edit, and taken whole it would undo it. So name every field an edit
changes in `changedFields` (`replaceAndEnqueueDiff` does it for you); a field
it leaves out comes from the queued operation.

What is never folded:

- **An operation a push has taken.** The push reads the operations it sends
  and marks them as taken (`markOutboxTaken`, `last_tried_at` in
  `sync_outbox_meta`) in one transaction. From then on the server may apply
  them — or may have, when the answer never came — and a retry must be the
  same request under the same idempotency key. An edit made while the push
  is out is a new operation; when the first one is through, it is re-based
  onto the version the server returned, as before. A failed operation stays
  taken: edits made after the failure fold into the one queued behind it, so
  an outage costs at most two operations per row. The one queued behind is
  based on what the one before it is based on — the last server version this
  device holds — whatever base its writer gave it: an app bases an edit on
  its local row, whose `updated_at` is by then the earlier edit's own write
  time, a version the server never had. (Behind a creation, which has no
  base, it keeps its own until the creation's push re-bases it; an operation
  given no base keeps none.) `enqueue` does the same.
- **Deletes.** A delete is never folded, nothing is folded into one, and
  nothing is folded across one: a row created again after a delete gets an
  operation of its own after it.
- **Operations queued without the mark** — by `enqueue`, or by a version of
  this package that did not have coalescing. `enqueueCoalescing` marks what it
  queues with a `sync_outbox_meta` row without `last_tried_at`; without that
  table nothing is folded.

Toggled and toggled back, the operation carries the value the row started
from, and it is still sent: the server may have moved in the meantime, and
the conflict check needs the round trip.

`watchPendingPushCount()` counts operations, so it now counts rows with
changes waiting — one per row edited since its last send, plus one for an edit
made while that row's send was out — not edits. Say "3 changes waiting", not
"3 edits". How many edits went into one operation is not recorded; that would
need a column in `sync_outbox`, and with it a migration in every app.

A writer made with `SyncWriter(db, coalesce: false)` (or
`db.syncWriter(coalesce: false)`, `SyncRepository(coalesce: false)`) queues
every write as an operation of its own, as all writers used to: for a server
that has to see every edit as a request of its own.

`pushOnEnqueue` is unchanged: every write, folded or not, restarts the
debounce of its kind, so a burst of edits of one row is one push carrying one
operation.

### `take({int limit = 100})` — Get Operations for Sending

```dart
Future<List<Op>> take({int limit = 100, Set<String>? kinds, int? maxTryCountExclusive})
```

Returns queued operations in the order they are sent (`ts`, then insertion order), of `kinds` when given. Stuck operations are included unless `maxTryCountExclusive` is given. The `limit` parameter restricts the count.

```dart
// Get up to 100 operations (default)
final ops = await engine.outbox.take();

// Get the first 10 operations
final ops = await engine.outbox.take(limit: 10);
```

> `take()` does not remove operations from the queue. Use `ack()` for removal.
> Nor does it mark them as taken: a push loop of your own calls
> `markTaken(opIds)` for the operations it sends, in the same transaction in
> which it reads them, so that no edit is folded into an operation on its way.

### `ack(Iterable<String> opIds)` — Acknowledge Delivery

```dart
Future<void> ack(Iterable<String> opIds)
```

Removes operations from the queue by their `opId`. Called after successful delivery to the server.

```dart
final ops = await engine.outbox.take();
// ... send to server ...
await engine.outbox.ack(ops.map((op) => op.opId));
```

If an empty list is passed, the method returns immediately without accessing the DB.

### `purgeOlderThan(DateTime threshold, {Set<String>? kinds})` — Purge Old Operations

```dart
Future<int> purgeOlderThan(DateTime threshold, {Set<String>? kinds})
```

Deletes all operations from the outbox with `ts <= threshold`, sent or not — of `kinds` when given, of every kind otherwise (every engine's on the database: `engine.outbox` is the database's outbox). Their metadata goes with them. Returns the number of deleted rows.

The outbox holds only what has not reached the server yet, so this gives up on those edits: the local rows keep them and look synced, with nothing left to say otherwise. It is not routine cleanup — a queue that has been growing for a week holds a week of changes. To get rid of operations that keep failing, use `dropStuckOperations()`, which puts the rows back the way the server has them.

```dart
// Give up on everything queued more than 30 days ago
final deleted = await engine.outbox.purgeOlderThan(
  DateTime.now().subtract(Duration(days: 30)),
);
print('Dropped $deleted unsent operations');

// Give up on one kind's old edits; the others keep waiting
await engine.outbox.purgeOlderThan(
  DateTime.now().subtract(Duration(minutes: 1)),
  kinds: {'labels'},
);
```

### `hasOperations()` — Check for Pending Operations

```dart
Future<bool> hasOperations()
```

Checks whether there is at least one operation in the queue — stuck ones included, of `kinds` when given (`hasOperations({Set<String>? kinds})`). Internally calls `take(limit: 1)`.

```dart
if (await engine.outbox.hasOperations()) {
  // There are unsent changes
  await engine.sync();
}
```

### The Outbox as an App Shows It

```dart
Future<List<OutboxEntry>> getOutboxEntries({Set<String>? kinds, Set<String>? ids})
Stream<List<OutboxEntry>> watchOutboxEntries({Set<String>? kinds, Set<String>? ids})
Stream<List<OutboxEntry>> watchOutboxEntry(String kind, String id)
```

One `OutboxEntry` per queued operation, in the order they are sent: `opId`,
`kind`, `entityId`, `operationType` (`isDelete`, `isCreate`), `queuedAt`,
`tryCount`, `stuck`, `baseUpdatedAt`, `changedFields`, `lastError`,
`lastTriedAt`, `nextAttemptAt` and `hasUnresolvedConflict`. It is what a
per-item "synced / waiting / stuck / conflict" badge needs, read with the
package's own timestamp codec — an app does not read `sync_outbox` and
`sync_outbox_meta` itself. A row without entries is the same here and on the
server. The stream follows both tables and the engine's retry schedule.

```dart
engine.watchOutboxEntry('todos', todo.id).listen((entries) {
  final badge = switch (entries) {
    [] => 'Synced',
    _ when entries.any((e) => e.hasUnresolvedConflict) => 'Needs your decision',
    _ when entries.any((e) => e.stuck) => 'Stuck',
    _ when entries.any((e) => e.lastError != null) => 'Waiting to retry',
    _ when entries.every((e) => e.isCreate) => 'Only on this device',
    _ => 'Changes not sent yet',
  };
});
```

### Failed Operations, the Retry Budget and "Stuck" Operations

Every operation has a retry budget, `SyncConfig.maxOutboxTryCount` (default 5).
An operation that used it up is **stuck**: the engine's push no longer takes it
(it reads the outbox with `take(maxTryCountExclusive: maxOutboxTryCount)`), so
it cannot hold up the queue, and it stays in the outbox until you decide what to
do with it. `SyncRunResult.stuckOpsCount` tells you after every sync.
`getStuckOperations()` returns all of them, oldest first; `limit:` returns the
oldest n.

```dart
final stuck = await engine.getStuckOperations();   // look at them
await engine.retryStuckOperations();               // give them a new budget
await engine.dropStuckOperations();                // or give up on them
```

`dropStuckOperations()` does more than delete: a dropped operation's effect is
still in the local row, so each affected row is fetched from the server and
written back (or removed if the server does not have it). If the server
cannot be reached, the operation is kept — "nothing queued" always means
"same as the server". The server's version being one the app cannot read
leaves the row as it is (the operations are dropped as asked and a
`SyncErrorEvent` with a `ParseException` says so).

When newer operations of the same row are queued behind the stuck one (an
edit made after its send failed), they take over from it:

- they are based on what the dropped operation was based on — the last server
  version this device holds — so their push is a plain one when nothing else
  changed the row: no `409` from this device itself;
- they carry the server's row with their own `changedFields` laid over it, so
  the dropped edit does not reach the server with them (an operation that
  names no fields is left as it is: it said every field is its own);
- the local row becomes the server's with their fields — the dropped edit
  taken out — when every one of them is an upsert that names its fields.

Another device's write since then is still a conflict when they are pushed: a
real one. A row the server does not have keeps its newer operations as they
are.

A **conflict that cannot be resolved** uses the budget too: the server's
`409` carries a record `fromJson` cannot read, or your `conflictResolver` or
`mergeFunction` throws. It is reported as an `OperationFailedEvent`, the other
conflicts of the batch are settled as usual (each one is acknowledged as soon
as it is resolved), and after `maxOutboxTryCount` attempts the operation is
stuck instead of failing every sync of its kind. A resolution whose push
does not go through (`clientWins`, a merge) uses none of the budget: it is
reported as a `ConflictUnresolvedEvent` that says so and recorded as the
operation's `last_error`, and the conflict is resolved again at the next
sync.

The budget exists for operations the server will **never** accept (`400`,
`413`, `422`, a payload that cannot be serialized …). Only such failures use
it up. A failure that says nothing about the operation does not count, no
matter how often it happens:

| Failure | Counts against the operation? |
|---|---|
| No network, timeout (`NetworkException`, `TimeoutException`, `MaxRetriesExceededException`) | No |
| `401`, `403` — missing or expired credentials | No |
| `408`, `425`, `429` — "not now" | No |
| `5xx` — the server is down or broken | No |
| Any other `4xx`, or an error without a status | **Yes** |

So a device that is offline for a day, or whose token expired, keeps its whole
queue: the first sync that gets through delivers it. The failure is still
reported — `OperationFailedEvent` (with `willRetry: true`), `SyncStats.errors`,
and `last_error` / `last_tried_at` in `sync_outbox_meta`. The same rule is
available to your own code as `SyncErrorInfo.isEnvironmental`.

Before 0.2.2 **every** failed push counted, so five sync attempts without a
network parked everything that was queued. Operations parked that way stay
parked after the upgrade; call `engine.retryStuckOperations()` once if your
app may have users in that state.

If you write your own `TransportAdapter`, report failures so that the engine
can tell them apart: `PushError(NetworkException(...))` when the request did
not get through, `PushError(TransportException.httpError(status, body))` when
the server answered.

---

## CursorService (`engine.cursors`)

Service for managing sync cursors. A cursor is a `(ts, lastId)` pair that stores the position of the last received item for each entity type.

### The `Cursor` Model

```dart
class Cursor {
  const Cursor({required this.ts, required this.lastId});

  final DateTime ts;   // Timestamp of the last item
  final String lastId; // ID of the last item (for resolving ts collisions)
}
```

### `get(String kind)` — Get a Cursor

```dart
Future<Cursor?> get(String kind)
```

Returns the cursor for the specified entity type. `null` if no cursor exists (first sync).

```dart
final cursor = await engine.cursors.get('todos');
if (cursor != null) {
  print('Last sync: ${cursor.ts}');
  print('Last ID: ${cursor.lastId}');
}
```

### `set(String kind, Cursor cursor)` — Save a Cursor

```dart
Future<void> set(String kind, Cursor cursor)
```

Saves the cursor for an entity type. Uses `insertOnConflictUpdate` — creates a new one or updates the existing one.

```dart
await engine.cursors.set('todos', Cursor(
  ts: DateTime.now().toUtc(),
  lastId: 'last-entity-uuid',
));
```

### `reset(String kind)` — Reset a Cursor

```dart
Future<void> reset(String kind)
```

Resets the cursor for a single entity type to `ts = epoch(0), lastId = ''`. The next pull will load all data of this type.

```dart
// Reset only the cursor for todos
await engine.cursors.reset('todos');

// The next sync() will load all todos from the server
await engine.sync(pushKinds: {'todos'}, pullKinds: {'todos'});
```

### `resetAll(Set<String> kinds)` — Reset Multiple Cursors

```dart
Future<void> resetAll(Set<String> kinds)
```

Deletes cursors for the specified entity types from the `sync_cursors` table. Unlike `reset()`, this does not create records with zero values but completely removes the rows.

```dart
// Reset cursors for todos and projects
await engine.cursors.resetAll({'todos', 'projects'});
```

> The service cursors `__full_resync__` and `__full_resync_in_progress__` are not included in `kinds` and are not reset by this method.

### `getLastFullResync()` — Time of the Last Full Resync

```dart
Future<DateTime?> getLastFullResync()
```

Returns the timestamp of the last full resync. Stored as a special cursor with `kind = '__full_resync__'`. Returns `null` if full resync has never been performed.

```dart
final lastResync = await engine.cursors.getLastFullResync();
if (lastResync == null) {
  print('Full resync has never been performed');
} else {
  print('Last full resync: $lastResync');
}
```

### `setLastFullResync(DateTime timestamp)` — Update Full Resync Time

```dart
Future<void> setLastFullResync(DateTime timestamp)
```

Saves the timestamp of the last full resync. Called automatically at the end of a full resync.

```dart
// Usually no need to call manually
await engine.cursors.setLastFullResync(DateTime.now());
```

### `isFullResyncInProgress()` — Whether a Full Resync Was Cut Off

```dart
Future<bool> isFullResyncInProgress()
Future<void> setFullResyncInProgress({required bool inProgress, DateTime? at})
```

`isFullResyncInProgress()` is true while the `__full_resync_in_progress__` row
exists: a full resync started and has not finished, and the next sync that
pulls continues it. `setFullResyncInProgress` writes and removes the mark; the
engine calls it.

### When to Manage Cursors Manually

- **Reset a cursor for one type** — if data becomes inconsistent and a specific type needs to be reloaded
- **After schema migration** — if the table structure changed, reset the cursor and reload the data
- **Diagnostics** — check at which position the sync stopped

---

## Race Condition Protection

`SyncEngine` never runs two syncs of the same data at once. Callers that
overlap share a run when it does what they ask.

### How It Works

There is one run under way **per kind**, with what it does, and one for a
full resync:

```dart
/// The run under way for each kind: whether it pushes, whether it pulls,
/// and its future.
final Map<String, _KindRun> _kindRuns = {};

/// The full resync under way, if any.
Future<SyncRunResult>? _fullResyncFuture;
```

- A call for a kind whose run **covers** it — a push while a push runs, a pull
  while a pull runs — joins that run and gets its result.
- A call that asks for **more** than the run does waits for it, then runs the
  rest. A wake asking for a pull while the debounced push after a write runs
  is pulled after that push; it used to join the push-only run and never pull.
- Different kinds sync in parallel.
- While a full resync is running, every `sync()` call joins it.
- A full resync that starts while per-kind runs are under way — the debounced
  push after a local write, a sync of one kind — **waits for them** before it
  pushes. They have taken operations from the outbox that are not acknowledged
  yet; pushing at the same time would send those twice.

### What Happens with Concurrent Calls

```
Call 1: sync(pushKinds: {'todos'}, pullKinds: {'todos'})
          ──► run for "todos": push → pull ──► result
Call 2: sync(pushKinds: {'todos'}, pullKinds: {'todos'})
          ──► joins the run for "todos"
Call 3: sync(pushKinds: {'todos'}, pullKinds: const {})  (a push-only run
          is under way instead of call 1's) ──► joins it
Call 4: sync(pushKinds: const {}, pullKinds: {'todos'})  while that push-only
          run is under way ──► waits for it, then pulls "todos"
Call 5: sync(pushKinds: {'notes'}, pullKinds: {'notes'})
          ──► its own run, in parallel
Call 6: fullResync() ──► waits for the runs under way, then push → pull of everything
Call 7: sync() ──► joins the full resync
```

This prevents:
- Duplicate sending of outbox operations
- Parallel pulls with identical cursors
- Unnecessary server load
- A pull asked for and never done

---

## Event Stream (`engine.events`)

```dart
Stream<SyncEvent> get events => _events.stream;
```

A broadcast stream you can subscribe to for progress monitoring.

```dart
engine.events.listen((event) {
  switch (event) {
    case SyncRunStarted(:final runId, :final kinds, :final push, :final pull,
        :final trigger):
      print('Run #$runId ($trigger): $kinds push=$push pull=$pull');
    case SyncStarted(:final phase):
      print('Phase started: $phase');
    case SyncProgress(:final phase, :final done, :final total):
      print('$phase: $done/$total');
    case SyncCompleted(:final took, :final stats):
      print('Sync completed in ${took.inMilliseconds}ms');
      print('Stats: $stats');
    case SyncErrorEvent(:final phase, :final error):
      print('Error in $phase: $error');
    case FullResyncStarted(:final reason):
      print('Full resync: $reason');
    case ConflictDetectedEvent(:final conflict, :final strategy):
      print('Conflict: ${conflict.kind}/${conflict.entityId}');
    case ConflictResolvedEvent(:final conflict, :final resolution):
      print('Conflict resolved: ${conflict.entityId} -> $resolution');
    case CacheUpdateEvent(:final kind, :final upserts, :final deletes):
      print('Update $kind: +$upserts, -$deletes');
    case OperationPushedEvent(:final kind, :final entityId, :final operationType):
      print('Pushed: $operationType $kind/$entityId');
    case OperationFailedEvent(:final kind, :final entityId, :final error, :final willRetry):
      print('Error $kind/$entityId: $error (retry: $willRetry)');
    default:
      break;
  }
});
```

### Event Types

| Event | When Emitted |
|-------|-------------|
| `SyncRunStarted(runId, kinds, push, pull, trigger)` | Start of a run of one kind, or of a full resync |
| `SyncStarted(phase)` | Start of a push or pull phase |
| `SyncProgress(phase, done, total)` | After each pull page: the rows of the kind received so far (`total` is `done`: a pull is not told how many are coming) |
| `SyncCompleted(took, at, stats, runId, kinds, push, pull, trigger)` | Successful end of the run `runId` |
| `SyncErrorEvent(phase, error, stackTrace, runId, kind)` | A run failed (it ends with this instead of `SyncCompleted`), or a row of a run could not be read, stored or restored — a pulled row, the server's answer to a push; `dropStuckOperations`, and an engine refused another user's database (`DatabaseOwnerException`), report without a `runId` |
| `FullResyncStarted(reason)` | Start of a full resynchronization |
| `ConflictDetectedEvent(conflict, strategy)` | Data conflict detected |
| `ConflictResolvedEvent(conflict, resolution, resultData, alreadyOnServer)` | Conflict resolved; `alreadyOnServer` when the server had the change already and nothing was sent |
| `ConflictUnresolvedEvent(conflict, reason)` | Conflict could not be resolved |
| `DataMergedEvent(kind, entityId, ...)` | Data was merged |
| `CacheUpdateEvent(kind, upserts, deletes, waiting, unknownDeletes)` | A pulled page was stored: rows written, deletions, rows kept for their queued changes, tombstones of rows never here |
| `OperationPushedEvent(opId, kind, entityId, operationType)` | Operation successfully pushed |
| `OperationFailedEvent(opId, kind, entityId, error, willRetry)` | Operation failed |
| `PullPageProcessedEvent(kind, pageSize, totalDone, rows)` | A pulled page was stored (`rows` with `eventsCarryRows`) |
| `PushBatchProcessedEvent(batchSize, successCount, errorCount, conflictCount)` | A pushed batch was settled |

`SyncEvent` is sealed: a `switch` statement over it names every case, or ends
with `default` / `_` as the example above does.

---

## Dispose

### `engine.dispose()`

The `dispose()` method:

1. Calls `stopAuto()` and cancels pending debounced pushes and scheduled retries
2. Detaches the engine from the database's outbox hook
3. Closes the `events` stream — all subscribers receive `done`

**When to call:**

- On application shutdown
- On user logout
- When switching to a different database
- In the `dispose()` method of the widget that owns the `SyncEngine`

```dart
@override
void dispose() {
  engine.dispose();
  super.dispose();
}
```

> `dispose()` does not close the database (`db`) and does not cancel a currently running `sync()`: that run finishes quietly (its events go nowhere) and its `Future` completes as usual. If you close the database right after, wait for the sync first. Calling `sync()`, `syncRun()`, `fullResync()`, `fullResyncRun()`, `resumeConflicts()`, `startAuto()` or `setPushOnEnqueue()` on a disposed engine throws a `StateError` ("This SyncEngine was disposed; create a new one to keep syncing."). A handler that wakes up after a sign-out — a timer, an app coming back to the foreground — can check `engine.isDisposed` to see that there is nothing to do.

---

## Users

A device can be shared: one person signs out, another one signs in. The
engine's bookkeeping knows no user. It keeps **one pull cursor per kind**
(`sync_cursors`) and **one outbox** (`sync_outbox`) without a user column, and
it sends whatever is queued with the token the transport returns at that
moment. Several users in one database would therefore share both:

- A change alice queued while offline would be pushed with bob's token after
  a switch — into bob's account, or refused — but never as hers.
- Avoiding that means flushing the outbox before every switch, which is
  impossible offline, or throwing alice's unsent changes away.
- The cursor of a kind says "pulled up to here". After a switch it points
  into alice's history, so bob would miss everything older than it until a
  full resync — and switching back would need another one.

**Give every user a database of their own on each device.** Name it after the
device and the user — the example app uses `docs_example_<device>_<user>` —
treat a switch as closing one database and opening another, and let the
library check that a database is opened for its user:

```dart
Future<void> closeUser(
  SyncEngine<AppDatabase> engine,
  AppDatabase db, {
  Future<void>? syncInFlight, // the sync() you started, if one is running
}) async {
  engine.stopAuto();
  // dispose() does not cancel a sync that is under way, and closing the
  // database beneath it would fail it halfway: let it finish.
  await syncInFlight;
  engine.dispose();
  // ...stop everything else that uses the database (a SearchEngine:
  // stop(), then dispose()), and only then:
  await db.close();
}

Future<SyncEngine<AppDatabase>> openUser(
  String userId,
  Credentials credentials,
) async {
  final db = AppDatabase.open(name: 'docs_example_${deviceId}_$userId');
  try {
    // Claims the database for this user, or throws a DatabaseOwnerException
    // when another user claimed it first: before any screen shows it.
    await db.claimSyncOwner(userId);
  } on DatabaseOwnerException {
    await db.close();
    rethrow;
  }
  return SyncEngine<AppDatabase>(
    db: db,
    transport: RestTransport(
      base: apiUrl,
      // Asked before every pull and push: a token renewed after a 401 is
      // the one the very next request carries.
      token: () async => 'Bearer ${credentials.token}',
      // A request answered 401 is sent once more with this.
      refreshToken: () async => 'Bearer ${await credentials.refresh()}',
    ),
    tables: [/* the same registrations as before */],
    owner: userId, // the engine checks the same before it sends anything
  );
}
```

**The owner check.** `db.claimSyncOwner(userId)` claims the database for that
user the first time and checks it every time after: a claim for anybody else
throws a `DatabaseOwnerException` — a `DatabaseException`, not retried — that
names both users, and changes nothing. `db.getSyncOwner()` reads the claim. It
is a row of `sync_cursors` (`CursorKinds.owner`), so there is no new table, and
a database synced before it existed is claimed by the first claim. An engine
made with `owner` does the same before the first call that would send or change
something — `sync`, `syncRun`, `fullResync`, `fullResyncRun`, `resumeConflicts`,
`retryStuckOperations`, `dropStuckOperations` — and refuses another user's
database there, before any request. Every refusal also comes as a
`SyncErrorEvent` on `events`, which is how the push after a write, the
automatic sync and the retries — calls nobody awaits — report it. A claim that
held is read once per engine. Without `owner` the engine checks and claims nothing. Name the user by
a stable id, not a display name; an empty one is an `ArgumentError`.

What that keeps:

- **Unsent changes wait for their user.** They stay in that user's outbox
  until the user signs in again, and go out with the user's token. A switch
  while offline loses nothing and sends nothing on anybody else's behalf.
- **Switching back costs no pull.** Cursors, rows and outbox are where the
  user left them; the next sync is an ordinary incremental one.
- **Nothing else changes.** Conflict resolution, the retry budget and the
  full resync behave per database exactly as they do with one user.

The server has to do its part: stamp every record with the user of the token
that wrote it, return only the caller's rows from a pull, and answer a request
for another user's record the way it answers one for a record that does not
exist. A `401` — a token that expired or was signed out — is environmental
(`SyncErrorInfo.isEnvironmental`): the operation keeps its retry budget and
waits, and after the app has signed in again the next sync delivers it.
`RestTransport` sends a request answered `401` once more with the
credentials `refreshToken` returns, so a token that merely expired costs
nothing but the renewal.

Removing a user from a device is closing their database and deleting it —
the file natively, the IndexedDB or OPFS database on the web
(`WasmDatabase.probe(...).deleteDatabase`). What was never sent goes with it,
the claim too; what reached the server comes back with the first sync after
the next sign-in, which is a full resync of an empty database.

> The engine has no per-user namespace inside one database — no user column
> on the outbox or the cursors to keep two users apart. One database per user
> is what keeps the guarantees above, and the owner check turns a database
> opened for the wrong user into an error instead of a sync. To hand a
> database to another user, wipe the first one's data and every row of
> `sync_cursors`, which says where that user's pulls got to; the claim is one
> of those rows and goes with them.

---

## SyncConfig — Configuration

```dart
const SyncConfig({
  int pageSize = 500,                                  // Page size for pull
  Duration backoffMin = Duration(seconds: 1),          // Min retry delay
  Duration backoffMax = Duration(minutes: 2),          // Max retry delay
  double backoffMultiplier = 2.0,                      // Exponential backoff multiplier
  int maxPushRetries = 5,                              // Attempts of a throwing transport.push, with retryTransportErrorsInEngine
  Duration fullResyncInterval = Duration(days: 7),     // Full resync interval
  bool pullOnStartup = false,                          // Deprecated: SyncCoordinator(pullOnStartup:)
  bool pushImmediately = true,                         // Deprecated: SyncCoordinator(pushOnOutboxChanges:)
  Duration? reconcileInterval,                         // Deprecated: SyncCoordinator(autoInterval:)
  bool lazyReconcileOnMiss = false,                    // Deprecated: reserved, never read
  ConflictStrategy conflictStrategy = ConflictStrategy.autoPreserve,  // Conflict strategy
  ConflictResolver? conflictResolver,                  // Callback for manual strategy
  MergeFunction? mergeFunction,                        // Merge function
  int maxConflictRetries = 3,                          // Max conflict resolution attempts
  Duration conflictRetryDelay = Duration(milliseconds: 500),  // Delay between attempts
  bool skipConflictingOps = false,                     // Give up a conflict nobody can decide
  int maxOutboxTryCount = 5,                           // Retry budget of an operation
  bool skipInvalidPulledRows = true,                   // Skip (report, count) a pulled row the app cannot read or store
  bool retryTransportErrorsInEngine = false,           // Retry a throwing transport.push
  bool pushOnEnqueue = false,                          // Push after every write (and retry failed sends)
  Duration enqueuePushDebounce = Duration(milliseconds: 250),  // Debounce of pushOnEnqueue
  Duration? enqueuePushMaxWait,                        // Longest wait of a write for its push; null = none
  SyncClock? clock,                                    // "Now" for the engine; null = DateTime.now
  bool eventsCarryRows = false,                        // Push/pull events carry their rows
  Set<String> stampFields = const {},                  // Write stamps that never count as a difference in a conflict
})
```

`clock` is where the engine reads the time: when a full resync is due, when a
run ends, when an operation was tried and when it is tried again. Pass a clock
of your own to show a device whose clock is off, or to let a week go by in a
test; timers still run on real time.

`eventsCarryRows` makes the push and pull events carry the rows they are about:
`OperationPushedEvent` and `OperationFailedEvent` the operation's payload,
changed fields and base (and the server's answer to a pushed one),
`PullPageProcessedEvent.rows` the page's rows — what a log or a debugging view
shows without tapping the transport. Off by default, so that the events hold on
to no rows.

`stampFields` names fields the app stamps on every write — the device that
wrote it, say — which never count as a difference when a conflict checks
whether the server has the change already (see
[When There Is Nothing to Decide](./conflict-resolution.md#when-there-is-nothing-to-decide)).

> `pullOnStartup`, `pushImmediately`, `reconcileInterval` and `lazyReconcileOnMiss` are deprecated, and the engine ignores them. `SyncCoordinator` does the startup, periodic and debounced triggers; `SyncCoordinator.fromLegacyConfig` reads the first three.

---

## Complete Lifecycle Example

```dart
import 'dart:io';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

// 1. Create the database
final db = AppDatabase(
  NativeDatabase.createInBackground(File('app.db')),
);

// 2. Create the transport
final transport = MyRestTransport(
  baseUrl: 'https://api.example.com',
  authToken: userToken,
);

// 3. Create SyncEngine
final engine = SyncEngine(
  db: db,
  transport: transport,
  tables: [
    SyncableTable<Todo>(
      kind: 'todos',
      table: db.todos,
      fromJson: Todo.fromJson,
      toJson: (t) => t.toJson(),
      toInsertable: (t) => t.toInsertable(),
    ),
    SyncableTable<Project>(
      kind: 'projects',
      table: db.projects,
      fromJson: Project.fromJson,
      toJson: (p) => p.toJson(),
      toInsertable: (p) => p.toInsertable(),
    ),
  ],
  config: const SyncConfig(
    pageSize: 200,
    fullResyncInterval: Duration(days: 7),
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
);

// 4. Subscribe to events
final subscription = engine.events.listen((event) {
  switch (event) {
    case SyncCompleted(:final stats):
      if (stats != null) {
        print('Sync: +${stats.pushed}/-${stats.pulled} '
              'conflicts: ${stats.conflicts}');
      }
    case SyncErrorEvent(:final error):
      print('Sync error: $error');
    default:
      break;
  }
});

// 5. First sync (triggers fullResync since lastFullResync == null)
await engine.sync();

// 6. Start auto-sync
engine.startAuto(interval: Duration(minutes: 5));

// 7. Application work: adding data
await engine.outbox.enqueue(
  UpsertOp.create(
    kind: 'todos',
    id: newTodo.id,
    localTimestamp: DateTime.now(),
    payloadJson: newTodo.toJson(),
  ),
);

// 8. Immediate sync after user action
await engine.sync();

// 9. If needed — full resync
await engine.fullResync(clearData: true);

// 10. Shutdown
subscription.cancel();
engine.dispose();
await db.close();
```
