# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - Unreleased

A breaking release: the database type, the engine's kinds, the pull's
counts, empty ids, text a device cannot read back. `docs/migration.md`,
"From 0.2 to 0.3", has every step.
No schema change: `schemaVersion` stays as it is.

### Breaking

- **The database type is `SyncDatabaseMixin` wherever the library takes
  one.** `SyncEngine<DB extends SyncDatabaseMixin>` — and `SyncWriter`,
  `SyncEntityWriter`, `SyncRepository`, `SyncWriterDatabaseExtension`
  (`db.syncWriter()`), `ConflictService`, `PullService` and
  `StuckOperationsService` — instead of `DB extends GeneratedDatabase`;
  `SyncDatabaseDx` (`db.insertAndEnqueue(…)` and the other one-liners) is an
  extension on `SyncDatabaseMixin`. A database without the mixin compiled and
  failed when the engine or the writer was made (`ArgumentError: Database
  must implement SyncDatabaseMixin`), and the one-liners showed on every
  drift database; now it does not compile. **Migration:** a concrete type
  (`SyncEngine<AppDatabase>`, `createRestSyncEngine(db: appDatabase, …)`)
  needs nothing. Code generic over the database bounds it the same way —
  `DB extends SyncDatabaseMixin` for `DB extends GeneratedDatabase` — and a
  type argument `GeneratedDatabase` (a mock `SyncEngine<GeneratedDatabase>`,
  `SocketWakeListener<GeneratedDatabase>`) becomes `SyncDatabaseMixin` or the
  app's database class.
- **An engine acts on its own kinds only, and naming another is an
  `ArgumentError`.** `sync()` / `syncRun()` with a `pushKinds`, `pullKinds`
  or legacy `kinds` that names a kind the engine has no table for used to run
  it — a pull of nothing, and a push that took that kind's operations and
  sent them with this engine's transport; now it throws. So do
  `PushService.pushAll(kinds:)`, `resumeConflicts(kinds:)` and
  `getStuckOperations` / `retryStuckOperations` / `dropStuckOperations(kinds:)`
  for such a kind. Without `kinds` they act on the engine's own kinds
  (`SyncEngine.kinds`) instead of on everything queued; see "Fixed" for why.
  **Migration:** an app that syncs one engine per database sees no
  difference; with several engines on one database, name each engine's own
  kinds to it.
- **`SyncableTable.idOf` refuses an empty id** with a `StateError`, also one
  that `getId` returns, so the writer stops before it writes anything. An
  empty id is a server-assigned id that is not assigned yet — what the REST
  transport sends as a `POST` to the collection — and the engine cannot
  follow it: nothing puts the server's id into the local row, the
  placeholder row stayed beside the server's record, and every later upsert
  of it was another `POST`, another record. **Migration:** make the id on
  the device (a UUID) before the first write. `db.enqueue(op)` of a
  hand-made op is not checked.
- **A `SyncWriter` refuses text a device cannot read back the same: a NUL
  anywhere, a byte order mark at the start** (P36 in a browser, 2026-10-03).
  It refuses them where it refuses half an emoji (see "Fixed") — a string of
  an upsert's payload, or one in a list or a map inside it — and all three in
  the id of every operation it queues, an upsert's or a delete's. SQLite keeps
  a NUL (U+0000), but `package:sqlite3` on the web reads text back only up to
  it: `before\0after` came back `before` in a browser, while the server and
  every native device kept it whole, and the next edit made there sent the cut
  text to them. SQLite's text functions (`length`, `LIKE`, `substr`) stop at
  it too, and a server on Postgres cannot store it at all. A leading U+FEFF is
  dropped by UTF-8 decoding on every device, while the server keeps it. An id
  read back otherwise sends its operation to another record. The write throws
  an `ArgumentError` that names the field (`title`, `tags[1]`, `id`) and the
  index, and writes neither the row nor the operation; a U+FEFF inside a text
  is allowed, and so is every other control character. **Migration:** strip
  control characters where text comes in — a NUL is never typed, it comes from
  a cut buffer or an import — and drop a leading U+FEFF where a file is
  decoded; make ids of plain text (a UUID). `db.enqueue(op)` takes what it is
  given. A row that arrives by pull is stored as it comes: one holding a NUL
  is refused at its next edit through the writer until the app strips it.
- **`PullService.pullKind` and `pullKinds` return `PullStats`** — `pulled`,
  the rows received, and `errors`, the rows skipped (see "Changed") — instead
  of the received count as an `int`. **Migration:**
  `(await pull.pullKind(kind)).pulled`.
- **`SyncConfig.skipConflictingOps` gives up only a conflict nobody can
  decide**: the `manual` strategy without a resolver (decisions review,
  2026-10-03). It gave up every conflict a run left unresolved — a
  resolver's `DeferResolution`, a resolution whose write did not go through
  (an `autoPreserve` merge that met a network error), a record that kept
  changing for `maxConflictRetries` rounds: the operation was acknowledged
  unsent and its row set back to the `409`'s record, while the event said the
  operation stayed queued. Those keep their operation queued now, the flag on
  or off, and the next sync takes them up again. A given-up operation has
  one `ConflictUnresolvedEvent` that says so (it had two, "No conflict
  resolver provided for manual strategy" and "Resolution deferred"), and
  `ConflictResolutionResult.givenUp` tells the push. **Migration:** to give
  edits up on a conflict, use `serverWins` or a resolver that answers
  `DiscardOperation`.
- **A server row is written whole, nulls included** — see "Fixed" (soak
  round, F8). A column the server never sends is null in what `fromJson`
  makes of a server row, and every pull, every push's answer and the weekly
  full resync now write that null over it: in a table with drift's own data
  class, a column only the device fills is gone within a week. **Migration:**
  leave it out of `toInsertable` —
  `(n) => n.toCompanion(false).copyWith(localNote: const Value.absent())` —
  or keep it in a table of its own (`docs/database-tables.md`, "A Column Only
  the Device Fills").

### Added

- **The owner check: a database is synced for the user it was first claimed
  for.** The outbox and the cursors have no user column, so an engine of
  another user on a database would push the first user's queued changes with
  its own credentials and pull its rows into the first user's tables — the
  answer is a database per user, and this makes a mistake in that loud.
  `SyncDatabaseMixin.claimSyncOwner(user)` claims the database the first
  time and checks it every time after: a claim for anybody else throws a
  `DatabaseOwnerException` (a `DatabaseException`, not retried) and changes
  nothing; `getSyncOwner()` reads it. Call it right after opening a user's
  database. `SyncEngine(owner: user)` (and `createRestSyncEngine(owner:)`)
  claims it before the first call that sends or changes something — `sync`,
  `syncRun`, `fullResync(Run)`, `resumeConflicts`, `retryStuckOperations`,
  `dropStuckOperations`, and so the push after a write, the automatic sync
  and the retries — and an engine for another user is refused there, before
  any request, with the exception, which it also emits as a
  `SyncErrorEvent`. Without an owner nothing is checked or claimed, as
  before. No schema change: the claim is a row of `sync_cursors`
  (`CursorKinds.owner`), so a wipe that hands a database to another user —
  which has to drop the first user's cursors anyway — drops it too.
- `PullStats.errors`: the rows a pull skipped.
- `SyncEngine.kinds`: the kinds of the engine's tables — what it syncs, and
  all it pushes.
- `OutboxService.purgeOlderThan(threshold, kinds:)` and
  `SyncDatabaseMixin.purgeOutboxOlderThan(threshold, kinds:)`: one kind's old
  operations given up alone (with their metadata), in one statement pair,
  through `(kind, ts)`. It took `getOutboxEntries(kinds:)` and an `ackOutbox`
  of what came back (the docs app's W9). Without `kinds`, every kind, as
  before.
- `SyncConfig.stampFields`, `ConflictResolvedEvent.alreadyOnServer` and
  `ConflictResolutionResult.alreadyOnServer`: see "Fixed" — a conflict with
  nothing to decide settles itself.
- `SyncDatabaseMixin.addOutboxCommittedListener` /
  `removeOutboxCommittedListener`: every listener hears of every operation
  a `SyncWriter` queues, after the commit, in the order they were added; one
  that throws does not keep the others from hearing (its error reaches the
  writer afterwards). Every engine adds one for `SyncConfig.pushOnEnqueue`
  and removes it on `dispose()`.

- **`SyncErrorEvent.runId` and `SyncErrorEvent.kind`.** A run that fails
  ends with a `SyncErrorEvent` instead of a `SyncCompleted`, and it had no
  way to say which run: an app that opened a run on `SyncRunStarted` could
  not close it (the docs app ran an automatic-sync timer of its own for that
  reason). The failure of a run now carries its `runId` and its kind — for a
  full resync, the kind it was pulling when it failed. The errors of single
  rows reported during a run (a pulled row that cannot be stored, a row that
  cannot be restored) carry their kind and the run's id; those of
  `dropStuckOperations` their kind. `SyncErrorEvent.of(phase, error,
  {stackTrace, runId, kind})` makes one; the positional constructor is
  unchanged. `PushService.pushAll`, `PullService.pullKinds` / `pullKind` and
  `ConflictService.resolve` take an optional `runId` for it.
- `SyncConfig(eventsCarryRows: true)`: the push and pull events carry the
  rows they are about — `OperationPushedEvent.payload`, `changedFields`,
  `baseUpdatedAt` and `serverData`; the same but the answer on
  `OperationFailedEvent`; `PullPageProcessedEvent.rows`, the page's rows — so
  that a log shows what went over the wire without tapping the transport.
  Off by default.
- `ConflictUtils.mergeInfoOf(local, server, merged)`: which fields of a merge
  came from which side.
- **The engine does not retry a failed send before the server allows it.**
  `TransportException.retryAfter` (and `SyncErrorInfo.retryAfter`) carry the
  wait a server asked for (`Retry-After` on a `429` or `503`;
  `offline_first_sync_drift_rest` sets it). The retry the engine schedules
  after a send that failed for want of a server (`SyncConfig.pushOnEnqueue`)
  comes back after the longer of its own backoff and that wait; it used to
  come back after its own backoff alone (QA RT-2).

- **Coalescing in the outbox.** `SyncDatabaseMixin.enqueueCoalescing(op)`
  (and `OutboxService.enqueueCoalescing`) folds an upsert into the latest
  queued operation of the same row when that is an upsert no push has taken
  yet, and returns the id of the operation that holds the change. The queued
  operation keeps its `opId`, its place in the queue and its
  `baseUpdatedAt`; it takes the new row — except the fields it changed and
  the new edit does not, which keep the queued values, so that a local row
  written over in between (a push's write-back, a pull) cannot undo an
  earlier edit — and the union of both `changedFields`. Deletes are never
  folded, nothing is folded into one or across one, and nothing is folded
  into an operation a push has taken. `SyncDatabaseMixin.markOutboxTaken` /
  `OutboxService.markTaken` record that a push handed operations to its
  transport (`last_tried_at` in `sync_outbox_meta`); the engine's push reads
  and marks a batch in one transaction. `SyncWriter(coalesce:)`,
  `db.syncWriter(coalesce:)` and `SyncRepository(coalesce:)` choose; the
  default is `true`.
- `Conflict.operationType` (`OpType.upsert` or `OpType.delete`) with
  `isDelete`, and `Conflict.isServerDeleted` / `serverDeletedAt`: whether the
  server's row is a tombstone. "Deleted here, changed elsewhere" and "edited
  here, deleted elsewhere" no longer have to be guessed from an empty
  `localData`. A `Conflict` made by hand is an upsert unless it says
  otherwise. `docs/conflict-resolution.md` has what each resolution does with
  an edit against a tombstone.
- **An outbox view:** `SyncEngine.getOutboxEntries({kinds, ids})`,
  `watchOutboxEntries({kinds, ids})` and `watchOutboxEntry(kind, id)` return
  `OutboxEntry`s — `opId`, `kind`, `entityId`, `operationType` (`isDelete`,
  `isCreate`), `queuedAt`, `tryCount`, `stuck`, `baseUpdatedAt`,
  `changedFields`, `lastError`, `lastTriedAt` and `nextAttemptAt` — read from
  `sync_outbox` and `sync_outbox_meta` with the package's own timestamp
  codec (microsecond bases, millisecond rows of older versions). An app no
  longer reads those tables, or copies the codec, for per-item sync states.
  The same without the engine's retry times:
  `SyncDatabaseMixin.getOutboxEntries` / `watchOutboxEntries`.
- **Unresolved conflicts survive a restart.** The push writes a conflict
  down with its operation as soon as it has it — before the resolver is
  asked, which may be a dialog the app is closed over — and settling the
  conflict removes the mark. `SyncEngine.getUnresolvedConflicts({kinds})`
  returns the ones still waiting for a decision (a `DeferResolution`, a
  resolver that never answered) as the `Conflict` they were, with the
  server's row as it was then; `OutboxEntry.hasUnresolvedConflict` marks
  their rows; `SyncEngine.resumeConflicts({kinds})` pushes their kinds so
  that each is detected again, against what the server has now, and handed
  to the strategy or resolver. No new table: the mark is the operation's
  `sync_outbox_meta.last_error`, as `Unresolved conflict: {json}`
  (`SyncDatabaseMixin.recordOutboxConflict`, `OutboxService.recordConflict`,
  `SyncDatabaseMixin.getUnresolvedConflicts`).
  `ConflictResolutionResult.resolution` names the resolution that was
  applied.
- **A failed send is retried by itself while `pushOnEnqueue` is on.** A push
  that fails for a reason that is not its operations' own — no connection,
  a timeout, expired credentials, a server that is down
  (`SyncErrorInfo.isEnvironmental`) — schedules a push-only run of that kind
  after `SyncConfig.backoffMin`, each further failure in a row waiting
  `backoffMultiplier` times longer, up to `backoffMax`. A run that gets
  through, or fails only for reasons a retry does not fix (the server turned
  an operation down, a conflict waits for a decision), drops it; so do
  `setPushOnEnqueue(false)` and `dispose()`. `SyncTrigger.retry` names
  those runs, and `OutboxEntry.nextAttemptAt` says when the next one is.
  The operation used to wait for the next write or a sync the app started.
- `SyncEngine.fullResyncRun({clearData})`: `fullResync()` answered with the
  run's `SyncRunResult` — counts, kinds, duration, stuck operations and the
  first error — what `syncRun()` is to `sync()`. `fullResync()` still
  returns `SyncStats`.
- `SyncConfig.clock` (a `SyncClock`, default `DateTime.now`) and
  `SyncConfig.now()`: the engine reads "now" from it wherever it read the
  device clock — when a full resync is due, when a run starts and ends
  (`SyncCompleted.at`, `SyncRunResult.duration`), when an operation was
  tried and failed and when it is retried, the local time of a merged push.
  A device whose clock is off, or a week going by for `fullResyncInterval`,
  can be shown or tested without waiting. Timers still run on real time.
  `SyncClock` moved to `src/sync_clock.dart`; `sync_writer.dart` re-exports
  it. `CursorService.setFullResyncInProgress(at:)` takes the time.
- `SyncEngine.setPushOnEnqueue(bool)` and `SyncEngine.pushOnEnqueue`: turn
  `SyncConfig.pushOnEnqueue` on or off while the engine runs, without
  building a new one ("send right after every change" in a settings screen).
  Off, the pushes waiting for their debounce are cancelled too. `SyncConfig`
  stays immutable.
- `SyncTrigger` and `sync(trigger:)` / `syncRun(trigger:)`: what started a
  run — `manual` (the default), `auto` (the periodic timer of `startAuto`),
  `enqueue` (the debounced push after a local write), `wake` (for a wake
  listener to pass) or `retry` (a retry the engine scheduled after a failed
  push). `SyncRunStarted` is emitted once per run — of one kind,
  or a full resync — with a `runId`, the `kinds`, whether it pushes and
  pulls, and the trigger; `SyncCompleted` carries the same fields, so an
  app can tell which run ended and what started it. `SyncStarted(phase)` is
  still emitted per phase inside the run.
- `SyncableTable.entityIdColumn`: the column whose value is the entity id
  this library keys operations on — the single primary-key column when there
  is one, otherwise the column named `id`, and null when the table has
  neither.
- `SyncEngine.getStuckOperations(limit: …)`: the oldest `limit` stuck
  operations. Without it you get all of them, as the method now does by
  default.
- `SyncDatabaseMixin.resetStuckOutbox` / `OutboxService.resetStuck`: give
  every stuck operation (of the given kinds) a new retry budget in one
  statement and return how many there were.
- `SyncConfig.enqueuePushMaxWait` (edge-cases round, SP6): the longest a
  write waits for the push after it (`pushOnEnqueue`), however the writes keep
  coming. The debounce restarts at every write, so writes less than a
  debounce apart pushed nothing until they stopped; with a max wait the first
  write of a burst sets a deadline the writes after it do not move, and the
  push goes out at the debounce or the deadline, whichever comes first.
  `null`, the default, keeps the debounce alone.
- `SyncDatabaseMixin.takeOutbox(firstPerEntity: true)` /
  `OutboxService.take(firstPerEntity: true)`: only the first operation of each
  row, `limit` counting rows — what a push sends (see "Fixed": one row's
  backlog).

### Changed

- **A conflict's resolution is written based on the version it was decided
  against, not forced** (C-3 of the core review of 2026-09-27, F-4 of the
  edge-case round). `AcceptMerged`, and `AcceptClient` of every strategy but
  `clientWins`, go out through `TransportAdapter.push` — `baseUpdatedAt` the
  `updated_at` of the record the `409` carried, an idempotency key of their
  own (`{opId}:resolve:{fingerprint}` as the op's `opId`) — instead of
  `forcePush`. A server that holds a newer record by then — another device
  wrote it, or resolved the same conflict — answers `409` with it, and the
  conflict is resolved again against it: the strategy runs again, a
  resolver is asked again (a `ConflictDetectedEvent`, and for a merge a
  `DataMergedEvent`, each round), `SyncConfig.maxConflictRetries` rounds at
  most; then a `ConflictUnresolvedEvent` says the record kept changing, and
  the next sync resolves it again. The forced push wrote over such a record
  unseen: a dialog answered after another device's resolution replaced it.
  Forced as before: `clientWins` (this device's version wins over whatever
  the server holds), a record without a readable `updated_at`, and a write
  the server answers with the very version it was based on — a server that
  cannot match its own versions (`docs/backend-transport.md`, "Comparing
  Versions") would turn down every conditional write. The reason recorded
  when a resolution does not go through reads "The push of the resolution
  did not go through; …" ("The forced push …" before). **For a
  `TransportAdapter`:** `push` also carries a resolution's write, an op
  whose `opId` is in no outbox. **For a server:** nothing new — a stale
  write is answered `409` with the record, like any other.
- **A skipped pulled row is the error it is, and an error of the run.** A
  row the pull skips (`SyncConfig.skipInvalidPulledRows`, the default) was
  reported as a `ParseException`, also when the database refused it — the
  docs app's 300-character title against a 255-character column read as
  "the server sent something we cannot read" — and `SyncStats.errors`
  counted the push's failures only: "3 received, 0 errors". Now a row the app
  cannot read (`fromJson` throws) is a `ParseException`, "… that could not
  be read: …", one the database refuses a `DatabaseException`, "… that could
  not be stored: …" (category `database`), both with the row's id, kind and
  run; and every skipped row counts in `PullStats.errors` and in the run's
  `SyncStats.errors` — on `SyncCompleted`, `sync()`, `syncRun()` and
  `fullResyncRun()` — beside the push's. `SyncStats.pulled` still counts
  every row received. **Migration:** a UI that says "N errors" now counts
  those rows; code that took `ParseException` for "a skipped row" takes a
  `DatabaseException` with a `kind` as one too.
- **`DataMergedEvent` is emitted for every merge**: the `merge` strategy's
  and a resolver's `AcceptMerged` too, not only `autoPreserve`'s (it was the
  one a log could not tell from the others without reading
  `ConflictResolvedEvent.resultData`). The fields come from the resolution's
  `MergeInfo` when it has one, otherwise from
  `ConflictUtils.mergeInfoOf`. Not for a delete, which nothing is merged
  into.
- **`TableConflictConfig.timestampField` is read** — by `lastWriteWins`: the
  side whose record holds the later value of that field wins; either side
  without a readable value falls back to the times (the operation's, the
  server version's). It is `String?` now and null by default. It used to
  default to `'updatedAt'` and was documented as reserved and never read;
  reading `updatedAt` by default would have changed the verdicts of apps
  whose `updatedAt` is the version they edited rather than an edit time.
  Declare it for a record that carries its own edit time, which the server
  stores as it is sent.
- `ConflictService.resolve` takes an optional named `runId`: a class that
  implements or overrides it (a test double) has to add the parameter.
- **A row with operations queued shows this device's version.** The push
  wrote the server's answer to an operation into its row whatever else of
  that row was queued: a todo created and deleted before a push came back,
  "synced", after a push-only sync — the answer to the upsert un-deleted the
  row, and the `DELETE`'s `204` writes nothing back — until a pull brought
  the tombstone; an edit made while its row was in flight reverted on screen
  for a round trip (the docs app's probes P12 and P7, QA F18). Now the push's
  write-back, the pull, the resolution of an earlier operation's conflict and
  the restore of `skipConflictingOps` leave a row with operations queued —
  taken or not, stuck or not, with a base or without — as it is. The
  operations behind a pushed one still carry the server's row and version
  (the re-base), and the write-back of the last of them makes the row the
  server's. A pulled version of such a row is not stored — the queued
  operation meets it as a conflict when it is pushed — and
  `CacheUpdateEvent.waiting` counts it. `fullResync(clearData: true)` keeps
  the rows with operations queued (a table without
  `SyncableTable.entityIdColumn` is cleared whole, as before).
  `SyncDatabaseMixin.queuedEntityIds` and `OutboxService.queued` say which
  rows have operations queued. "What a Row Shows" in `docs/sync-engine.md`.
- **`DiscardOperation` leaves the row as the server has it.** It removed the
  operation and left its edit in the local row, trusting a later pull to
  bring the server's version; a pull that ran while the operation waited no
  longer stores that version (see above), so the row would have kept the
  dropped edit and looked synced. The resolution now writes the conflict's
  server row — not over a later operation of the row — and the operations
  queued behind are re-based onto it. A server row the app cannot read is
  reported as a `SyncErrorEvent`, and the operation is dropped as asked.
- **A pulled page is one commit: its rows and the cursor that moves past
  them.** The rows were written in the batch's transaction and the cursor on
  its own, two commits per page — on a device each is a write to storage, on
  the web one to IndexedDB or OPFS — and the cursor could be committed apart
  from the rows it stands for. A full resync writes its bookkeeping the same
  way: the cursors reset, the tables cleared (`clearData`) and the "under
  way" mark in one transaction, the time it finished and the mark removed in
  another; they were one commit per statement. `CacheUpdateEvent` and the
  `SyncErrorEvent` of a row that could not be stored are emitted once the
  page is committed. Found by the docs app's probes P4, P11 and P13.
- **`SyncWriter` folds an edit into the queued operation of the same row**
  (see Added): toggling a todo twice is one operation and one request, not
  two, and `watchPendingPushCount()` counts rows with changes waiting rather
  than edits. An edit made while the row's operation is being pushed is
  still an operation of its own, re-based when the first one is through. The
  operation that goes out carries the first edit's `opId`, so an
  `OperationPushedEvent` names that one. Why: N edits were N requests, and an
  app that promised "a burst of edits is one request" could not keep it.
  `SyncWriter(db, coalesce: false)` keeps one operation per write. A plain
  `db.enqueue(op)` never folds.
- The push writes `last_tried_at` of the operations it sends when it takes
  them, not only when they fail: it is the mark that keeps edits out of an
  operation on its way, and it makes `last_tried_at` the time of the last
  attempt for every operation. A `last_error` stays until the operation
  fails again or goes through. A batch is read and marked in a transaction
  of its own, one more per batch.
- `purgeOutboxOlderThan` removes the `sync_outbox_meta` rows of what it
  purges (K2-13); they used to stay behind.
- While a conflict waits for a decision, its operation's
  `sync_outbox_meta.last_error` holds `Unresolved conflict: ` and the
  server's side as JSON (see Added). An app that reads that column itself
  sees it; `OutboxEntry.lastError` is null for it. A resolution whose forced
  push fails is recorded as the operation's `last_error` (not counted
  against its retry budget); it used to leave no trace in the outbox.
- **`preservingMerge` names the server fields that differ, system fields
  included.** `PreservingMergeResult.serverFields` — and with it
  `MergeInfo.serverFields` and `DataMergedEvent.serverFields` of an
  `autoPreserve` merge — used to list every non-system server field, also
  the ones both sides held alike, and none of the system fields it took from
  the server. An edit merged into a row the server had deleted kept the
  server's `deleted_at` without a word: the edit went into the tombstone and
  a log said "nothing from the other device". Now the set holds the fields
  whose merged value is the server's and differs from the local one —
  `deleted_at` and `updated_at` among them when they differ (timestamps are
  compared as moments). Leave out `ConflictUtils.systemFields` for a list of
  the fields a user would call "theirs".
- **The outbox is dispatched in the order edits were queued, whatever the
  device clock did in between.** The stored `ts` never goes backwards: an
  operation stamped earlier than the latest queued one takes one millisecond
  past it. A clock stepping back — an NTP correction, a time zone fixed by
  hand — used to push the later edit first and let the earlier one overwrite
  it, on the server and, written back, on the device. `Op.localTimestamp`
  read back from the queue is the stored stamp.
- Docs: `purgeOlderThan` gives up on unsent edits and is not routine cleanup
  (`dropStuckOperations` is what gets rid of operations that keep failing).
- `SyncDatabaseMixin.getStuckOutbox` and `OutboxService.getStuck` take an
  `int? limit` whose default, null, returns every stuck operation; it used to
  be 100. Pass `limit: 100` if you relied on that.
- `retryStuckOperations()` is one `UPDATE`, whatever the number of stuck
  operations, and reads none of them.
- `ConflictUtils.preservingMerge` merges lists in O(n + m) instead of
  O(n · m): every local item used to be looked for in the whole server list,
  a pause on every conflict for lists of a few thousand items.
- The push reads the local rows it restores sub-millisecond base digits from
  with one `SELECT` per kind (and per 500 ids) instead of one per operation,
  and none for operations whose base needs nothing. Internal: that recovery
  moved out of `PushService` into its own class; no API change.

### Fixed

- **A long queue of one row is re-carried in one batch per pass** (soak
  round). Every operation of a row that goes through makes the push carry
  the server's answer into the row's operations still queued — and it did so
  with one `UPDATE` per operation, one round trip each to the database (to
  its isolate, in an app). A row edited n times while offline, each edit an
  operation of its own (`SyncWriter(coalesce: false)`, raw `enqueue`), paid
  n²/2 of them: 2 000 edits of one row beside 1 000 other rows took 147 to
  199 s to push on a soak device, 1 to 2 ms a request. Now the rewrites of a
  pass are one batch, and the payloads are what they were: the same push
  takes 25 s instead of 147 s, back to back on the same device (database on
  its own isolate).
- **A server row is written whole, nulls included** (soak round). Every
  write of a row the server sent — a pull, the answer to a push, the
  server's side of a conflict, a stuck row restored,
  `SyncRepository.upsertFromServer` — is an upsert, and drift asks an
  upsert's row for its columns with `nullToAbsent`. A table with drift's own
  data class (no `@UseRowClass`) then left every null field out, and the
  column kept what it held: a field the server set back to null stayed set
  on the device, and a row the server brought back — an edit that won over a
  delete — stayed deleted (`deleted_at`, `deleted_at_local`) on every device
  that had seen the delete, with nothing queued and nothing reported. Three
  soak devices editing and deleting the same rows for ten minutes disagreed
  at the first check: a todo live on the server and on one device, deleted
  on the two others, for good. Now a server row writes every column
  `getInsertable` maps, nulls included, as the insertable of
  `@UseRowClass(generateInsertable: true)` did already. A column of such a
  table that the server does not send is reset to null by every server row,
  as with `@UseRowClass`; `deleted_at_local`, the mark of a delete still
  queued, only once nothing of the row is queued — a row with operations
  queued is not written over.
- **A run reports its own errors** (edge-cases round, CC8). A run listened
  to the whole engine's events for its `SyncRunResult.firstError`: a run of
  another kind going at the same time — a live update of one kind, a push
  of another — that failed made this one report its failure, `hadErrors`
  true, although it had none. Now only a `SyncErrorEvent` of its own
  `runId` and an `OperationFailedEvent` of a kind it pushes count.
- **A full resync stamped while the clock ran ahead does not switch the
  periodic one off** (edge-cases round, CK4). Stamped with the device clock
  a year ahead, then set back, the last full resync was "in the future", and
  the next one was due only once the clock had caught up with it — a year
  and a week later. A stamp ahead of the clock now counts as done when the
  clock is set back, and is stamped so: the next full resync comes
  `fullResyncInterval` after that.
- **A full disk during a pull no longer stores half a page and moves the
  cursor past the rest** (edge-cases round, LS3). The rows of a page whose
  batch failed were stored one by one, to skip the one bad row — but on a
  full disk SQLite had rolled the whole transaction back already, so those
  inserts and the cursor ran outside it and stuck: 2 of 50 rows stored, the
  cursor past all 50, and the next sync pulled nothing. Only a row the
  database refuses — a constraint (SQLITE_CONSTRAINT, read from the native
  `SqliteException` and from drift's `DriftRemoteException` alike) or drift's
  own `withLength` check — is skipped that way now. Anything else fails the
  page before another statement runs: nothing of it is stored, the cursor
  stays, and the pull throws a `DatabaseException` that names SQLite's code
  ("… could not be stored (SQLITE_FULL: …)"), whose cause is SQLite's error —
  it was a `SyncOperationException` wrapping drift's
  `CouldNotRollBackException` ("cannot rollback - no transaction is active").
  A strict pull's (`skipInvalidPulledRows: false`) constraint failure is that
  `DatabaseException` too.
- **A kind that fails during a full resync no longer stops the kinds after
  it** (edge-cases round, FA11). A full resync pulled its kinds one after the
  other and the first failure ended it: a kind the server does not have yet,
  or one answering `403` or `5xx` for a while, left every kind after it
  unsynced — on a new device's first sync, and from the weekly full resync on
  at every sync, for as long as it failed. Each kind is pulled on its own now:
  a failure is reported when it happens (`SyncErrorEvent` with its `kind`),
  the other kinds are pulled all the same, and the first failure is thrown at
  the end, without a second event. The in-progress mark stays, so the next
  sync continues the resync — the kind that failed from where it stopped, the
  others from their cursors, not from zero again.
- **Versions sent as epoch numbers move the cursor** (edge-cases round, PR3).
  `parseServerTimestamp` read an integer as a string and refused it; the pull
  then found no position in the page, its cursor stayed, and every sync pulled
  the same rows again — with more rows than a page, only the first page ever
  arrived. An integer is read as milliseconds since the epoch now, wherever
  the engine reads a server version (an integer out of a `DateTime`'s range is
  a `FormatException`). A pulled page of which no row names a version the
  engine can read and an id is reported: a `SyncErrorEvent` with a
  `ParseException` on the run (its kind, the value the first row sent).
- **One row's backlog no longer holds the other rows back** (edge-cases round,
  SP11). A push took the oldest `pageSize` operations and kept the first of
  each row among them: 600 queued edits of one row (`coalesce: false`) ahead of
  one edit of another sent that one in the 102nd request. The first operation
  of each row is taken in SQL now, before the page's limit, along the outbox's
  indexes (the row's own operations through `(kind, entity_id)`); per row
  nothing changes — one operation per pass, in queue order.
- **`SyncOperationException` says its cause** (edge-cases round). Its
  `toString()` left out the cause the base `SyncException` text names: a log read
  "Pull failed for kind=todos (phase: pull)", not the `FormatException`, the
  full disk or the `TypeError` behind it. It adds `Caused by: …` now.
- **A local write on a full disk throws a `DatabaseException`** (edge-cases
  round, LS3). A `SyncWriter` write that SQLite rolled back by itself threw
  drift's `CouldNotRollBackException` ("cannot rollback - no transaction is
  active"), the full disk two causes down. It is a `DatabaseException` naming
  SQLite's code now ("The local write of "todos" 42 was not stored
  (SQLITE_FULL: …)"), whose cause is SQLite's error; the write stays atomic.
- **Half an emoji is refused by the writer** (edge-cases round, SZ5). A string
  cut by code units through an emoji holds half a surrogate pair, which SQLite
  (UTF-8) stores as U+FFFD — on this device and every other one — while the
  server keeps it as sent: the two differed, silently, until the row was next
  edited. A `SyncWriter` write whose payload holds one (a string, or one in a
  list or a map of it) throws an `ArgumentError` naming the field (`title`,
  `tags[1]`) and writes nothing. `db.enqueue(op)` takes what it is given.
  A NUL and a byte order mark at the start of a text are refused the same
  way, and the three in an operation's id too: see "Breaking".
- **A push the server took is acknowledged even when its answer cannot be
  written back.** The answers of a batch were written into their rows in
  the transaction that acknowledges the batch; one this app could not read —
  a `2xx` whose body names the row but that `fromJson` throws on — failed
  that transaction: nothing was acknowledged, the push failed, and the
  operations the server had applied were sent again at every sync, failing
  the same way. Each answer is written on its own now: one that cannot be
  read (`ParseException`) or stored (`DatabaseException`) is reported as a
  `SyncErrorEvent` with its kind and id and counted in `PushStats.errors`,
  its row keeps what this device wrote, and the batch is acknowledged; the
  operations queued behind it are based on the version the answer names.
- **A conflict with nothing to decide settles itself** (QA N22). Two
  windows of the docs app set a todo "done: no"; the second push met a `409`
  and the conflict dialog asked, with nothing different anywhere. Now, before
  the strategy or the resolver is asked: an edit every field of which it
  changed (`changedFields`; every field of its row when it names none, apart
  from `SyncConfig.stampFields`) holds the same value on the server, and a
  delete of a row that is a tombstone there, are acknowledged with nothing
  sent, and the row becomes the server's — with what the other device
  changed besides. `ConflictResolvedEvent(resolution: AcceptServer(),
  alreadyOnServer: true)`; the run counts the conflict as resolved. The
  version, `created_at` and the id never count as a difference. A field the
  edit changed that differs on the server, and an edit of a row deleted
  there, are asked about as before. `autoPreserve` no longer merges such a
  conflict and forces the identical row; `clientWins` no longer forces a
  second delete of a tombstone.
- **Two engines on one database each send their own operations** (QA N17,
  the labs round). The outbox is the database's, and an engine took what it
  found there: the full resync of the docs app's session engine pushed every
  queued operation, so the readings its batch engine had queued went out as
  plain `PUT /readings/<id>` (400 ×2) inside "Sync — full resync". The full
  resync, `sync()`, the push after a write and its retries,
  `resumeConflicts()`, the stuck operations and `PushService.pushAll` now
  work on the engine's kinds; the run's `stuckOpsCount` counts them. A full
  resync of several kinds still reads the outbox along `(ts)` without a
  sort (`kind` is kept off the index for more than one kind).
- **The engine made second no longer takes the first one's push after a
  write.** `SyncDatabaseMixin.onOutboxCommitted` was one hook, and every
  engine set it: made over the same database, the second engine silently
  replaced the first one's `pushOnEnqueue` — and scheduled pushes for its
  kinds as well. Each engine now listens on its own
  (`addOutboxCommittedListener`), follows its own kinds, and removes only
  its listener on `dispose()`. `SyncCoordinator(pushOnOutboxChanges: true)`
  watches the pending count of its engine's kinds.
- **A request that meets a full resync is no longer dropped** (QA WK-3). A
  `sync()` during a full resync — a wake from the server, the push
  `pushOnEnqueue` debounces after a write — joined the resync and got its
  result, whatever the resync had done already. A write queued after the
  resync's push waited for the next sync; a wake for a kind the resync had
  pulled before the change waited for the next change of that kind. Such a
  request still joins the resync (no pull beside its pages), and then runs
  what the resync no longer covers: the push of its kinds once the resync's
  push is over, the pull of the kinds whose pull the resync had begun.
- **The entries of one row are read through `(kind, entity_id)`.**
  `watchOutboxEntry(kind, id)` — what an item's sync badge follows — and
  `getOutboxEntries` / `watchOutboxEntries` with `kinds` and `ids` were
  planned on `(kind, ts)`: SQLite spared the sort by walking every operation
  of the kind to find the row's few (0.58 ms against 0.04 ms with 10 000
  operations queued, on every change of the outbox, for every badge on
  screen). The query now keeps its `ORDER BY` from an index when it asks for
  rows, so they are looked up and their handful sorted; the entries of a
  kind still walk `(kind, ts)` unsorted.
- **A pull no longer stores the tombstone of a row this device never had**
  (QA F9, SE-4). A new device's first pull stored every row ever deleted on
  the server and counted each as a deletion ("1337 received (122
  deletions)"). Such a tombstone deletes nothing here: it is not stored, and
  `CacheUpdateEvent.deletes` counts only tombstones written over a row the
  device had; the new `CacheUpdateEvent.unknownDeletes` says how many were
  left out. One lookup per page that has tombstones, on
  `SyncableTable.entityIdColumn` (a table without one stores them as
  before). `SyncStats.pulled` still counts every row received.
- **An operation queued behind another of its row is based on the server
  version the device holds** (QA F13, SE-2). An edit made after the row's
  operation was taken by a push — and failed — is an operation of its own,
  and its app bases it on the local row, whose `updated_at` is by then that
  earlier edit's own write time: a version the server never had (an item
  sheet read "based on the server version of 17:22:02" when every write at
  17:22:02 had been refused). `enqueue` — and so every writer, `coalesce:
  false` too — now gives an operation queued behind another of the same row
  the latest one's base; the push re-bases them all together once the one
  before is through, as before. An operation given no base keeps none (a
  creation, an unconditional delete); one queued behind a creation keeps its
  own until the creation's push re-bases it.
- **Discarding a stuck operation hands its row over to the newer ones queued
  behind it** (QA F25, SE-1). `dropStuckOperations()` dropped the stuck
  operation and left the later operations of its row as they were: on the
  base of the last bullet — a `409` from this device itself when they were
  sent ("changed on this device and, meanwhile, on another one") — and
  carrying the whole row with the dropped edit in it, which then reached the
  server after all. Now the server's row is fetched for such a row too (no
  connection: everything is kept, as for a row without later operations);
  the later operations are based on what the dropped one was based on and
  carry the server's row with their own `changedFields` laid over it; the
  local row becomes the server's with their fields. Another device's write in
  the meantime is still a conflict when they are pushed — a real one.
- **A sync completes on a fake clock.** Every run cancelled its listener on
  the events stream with an `await` in `finally`; that cancel completes in
  the root zone, which a fake-async test never runs, so `sync()`,
  `fullResync()` and everything awaiting them hung in an app's widget tests
  (a sign-out that waits for the sync under way). The cancel is no longer
  awaited: the listener hears nothing after it either way.
- A request for a kind whose run under way does less than it asks — a pull
  while the debounced push after a write runs, a push while a pull runs —
  used to join that run all the same, and the missing phase never happened:
  a wake from the server during a push-only run pulled nothing, and a
  "Sync" pressed then reported success without a pull. The request now waits
  for the run under way and then runs what it did not cover; a request the
  run covers still joins it.
- `pushOnEnqueue`: a write enqueued inside the caller's own transaction (the writer's transaction nested in it — read, edit, write in one, the shape of a repository) never pushed: the debounce timer was created in the transaction's zone and its push ran there after the transaction was over, every statement failing against the closed transaction, silently. The timer is now created in the zone the engine was built in (`EnqueuePushScheduler`).

- **A pulled update no longer deletes the row's local child rows.** The pull
  wrote rows with `INSERT OR REPLACE`, which deletes the row and writes a new
  one; with `PRAGMA foreign_keys = ON` that delete cascaded into every child
  table declared `ON DELETE CASCADE`, on every pulled update of a parent row.
  Pulled rows are upserted now, the way the push and conflict paths always
  wrote them.
- **An edit queued behind a resolved conflict no longer undoes the
  resolution.** An operation is enqueued with the whole row as the app had
  it. Pushed unchanged after an earlier operation of the same row was
  resolved — the server's version kept, or a merge — it put the resolved
  fields back the way they were: the other device's change, or the server's,
  lost as silently as a push can lose it. Queued upserts that name their
  `changedFields` are rewritten when a push or a resolution answers with the
  server's row: that row, with their own changed fields laid over it. An
  operation without `changedFields` says nothing about which fields are its
  own and is left as it is — `replaceAndEnqueueDiff` names them for you.
- `startAuto()` after `dispose()` throws a `StateError` instead of arming a
  timer that fired into a closed engine for as long as the app lived;
  `SyncEngine.isDisposed` says which state an engine is in.
- A pulled row the database refuses is reported with its id; the batch
  fallback used to report it without one.
- Exception messages name their type explicitly. `runtimeType` is minified
  on the web, where a message read `minified:Fk: …`.
- A resolution whose forced push fails (`clientWins`, a merge) is reported
  as a `ConflictUnresolvedEvent` that says so; the operation stays queued and
  the conflict is resolved again at the next sync. The app used to hear
  nothing, and the run's counters said only that there had been a conflict.
- **Discarding a creation now removes its row on tables keyed on more than
  one column.** `dropStuckOperations()` removes the local row when the server
  answers "not found", but it only did so for tables with a single-column
  primary key — an app that scopes every table to its owner
  (`primaryKey => {userId, id}`) got the operation dropped and the row left
  behind, the orphan that looks synced this method exists to prevent. The row
  is now found by `SyncableTable.entityIdColumn`. A table that has no such
  column keeps its row (nothing is guessed, a delete on the wrong column
  would take rows the user still wants) and reports a `DatabaseException` on
  the events stream, naming the table and the column it lacks; its operations
  are dropped as asked. A row the database itself refuses to delete is
  reported the same way, with its own message rather than the one about
  restoring a row from the server.
- **A base version keeps its microseconds on tables keyed on more than one
  column.** An operation enqueued before the outbox stored microseconds has a
  base truncated to milliseconds; the push recovers the full-precision value
  from the unchanged local row, which it could only find on a table with a
  single-column primary key. Everywhere else the truncated base went out and
  a server that compares versions for equality rejected it as stale. That
  lookup now uses `SyncableTable.entityIdColumn` too, and quotes the
  identifiers it interpolates.
- **Stuck operations beyond the oldest 100 are no longer left out.**
  `getStuckOperations()` listed, `retryStuckOperations()` reset and
  `dropStuckOperations()` settled at most the 100 oldest, without a word:
  with 250 stuck operations the list looked complete and a retry or a drop
  had to be repeated until nothing was left. All three now cover every stuck
  operation. The drop reads the stuck rows a page at a time, fetches each of
  them once, and ends when some cannot be fetched — those keep their
  operations and are reported, as before.
- **`ConflictUtils.preservingMerge` no longer drops a list item whose `id` is
  null.** Such an item matched every server item without an id, so it
  vanished from the merged list whenever the server list held one. A null id
  identifies nothing: the item is now compared by value, like an item without
  an id.

### Security

What a hostile or broken server can do to the client with its answers
(security pass, 2026-10-02; `test/hostile_server_test.dart`,
`docs/security.md`).

- **A pull ends when its pages stop moving the cursor.** A page that
  brought rows the cursor was already past — the same row under a new
  `nextPageToken` every time, or a page that named itself as the next one —
  was followed for good: the pull, and `sync()`, never returned. Such pages
  are followed like empty ones now: never again under the token they were
  asked with, and 32 in a row at most.
- **An answer about another record is not written over it.** The record a
  write was answered with — a push's `2xx`, a `409`'s, the push of a
  resolution's, the one fetched to restore a row whose stuck operations are
  dropped — was written by the id it carried, not by the operation's: a
  server that answered with the wrong record changed a row nobody pushed,
  and a merge settled against it was forced onto the right one, losing the
  server's newer version. Now a `2xx` is acknowledged and its record is
  neither written back nor carried by the operations queued behind (a
  `ParseException` on the events); a `409` settles nothing — the operation
  fails with a `TransportException` and stays queued; a resolution's answer
  and a fetched record are not written. The record's id is the one the
  table reads from it (`SyncableTable.idOf(fromJson(…))`); a creation
  without an id is not checked.
- **A row nested deeper than 256 levels is refused.** Decoding takes any
  depth; encoding, comparing and printing recurse and run out of stack a
  few thousand levels down. A pulled row nested 100,000 deep in a JSON column
  failed its page — and the kind's pull, at every sync, since the cursor did
  not move past it; a push answer that deep failed the push's transaction
  when an edit was queued behind it. Such a pulled row is skipped and
  reported like any row the app cannot read (`skipInvalidPulledRows`), such
  an answer is not written back, and such a conflict settles nothing.
- **A `Retry-After` holds the automatic retry back for a day at most.** A
  longer wait was the retry timer's own: on the web a timer keeps 32 bits of
  milliseconds (24.8 days) and fires a longer one at once, so a server that
  asked for a month was asked again as fast as it answered. A sync the app
  starts is not held back by it.

### Deprecated

- `SyncDatabaseMixin.onOutboxCommitted`: use `addOutboxCommittedListener` /
  `removeOutboxCommittedListener`. The field is kept as a single hook of its
  own, called after the listeners; no engine sets it any more, so an engine
  made afterwards no longer replaces it.

## [0.2.4] - 2026-09-21

### Fixed

- **One unreadable row no longer stops a kind from syncing.** `pullKind`
  called `fromJson` for every row of a page without a guard; a single row the
  model cannot read (a `null` where it needs a value, a field with another
  type) failed the page. The cursor only moves when a page was stored, so
  every later sync failed at the same place, forever. Such a row is now
  skipped and reported as a `SyncErrorEvent` carrying a `ParseException` with
  its id; the rows around it are stored and the cursor moves on. The same
  goes for a row the database rejects, for a page item that is not a JSON
  object at all (`RestTransport` hands over a lazily cast list), and for a
  row without `updated_at` or `id` at the end of a page — the cursor goes to
  the last row that names both. A full page that neither moves the cursor nor
  names a next page ends the pull instead of being requested again without
  end. `SyncConfig.skipInvalidPulledRows: false` restores the old, strict
  behaviour (useful while developing).
- **An interrupted full resync continues instead of starting over.** It reset
  all cursors first and recorded completion last, so a connection that
  dropped after page 3 of 200 meant page 1 again next time — on a flaky
  network it might never finish. The cursors a full resync reaches are kept;
  a marker cursor (`CursorKinds.fullResyncInProgress`) tells the next sync to
  carry on from them — whenever the last complete resync was, so the marker
  never outlives the work. `fullResync(clearData: true)` is still a clean
  slate.
- **A push-only sync no longer sets off the periodic full resync.** The
  full-resync check ran before the kind filters were looked at, so
  `sync(pushKinds: …, pullKinds: {})` — the debounced push after a local
  write — downloaded every table when the 7 days were up. It now waits for
  the first sync that pulls. (A database's very first sync is such a resync:
  if your first call is push-only, the initial download happens with the
  first call that pulls.)
- **An upsert the server answers with "not found" is no longer dropped
  silently.** `PushNotFound` was acknowledged like a success for every op:
  the user's edit vanished without an event or a counter. For an upsert it is
  now a rejection like any other 4xx — `OperationFailedEvent`
  (`TransportException`, 404), counted, stuck once the retry budget is used
  up. For a delete it still means "done".
- **Dropping operations no longer leaves their effect behind.**
  `dropStuckOperations()` only deleted the ops; the local row kept the edit
  that was given up, and with nothing queued it looked synced while it
  differed from the server. Every affected row is now fetched again
  (`TransportAdapter.fetch`) and written back, or removed when the server
  does not have it. An op whose row cannot be fetched right now is kept and
  reported. Rows are settled one by one (row and acknowledgement in one
  transaction), a row with newer operations still queued — also ones enqueued
  while the server was being asked — is left to them, and a server row the
  app cannot read is reported while the ops are dropped as asked. With
  `skipConflictingOps: true` the row becomes what the server reported in the
  conflict.
- **One conflict that cannot be resolved no longer fails every sync of its
  kind.** Conflicts of a batch were resolved in a loop and acknowledged
  together afterwards. Resolving can throw — the `409` carries a record
  `fromJson` cannot read, the app's `conflictResolver`/`mergeFunction` fails,
  the forced push loses the connection — and that exception skipped the
  acknowledgement of every conflict resolved before it (rows already
  rewritten, the merge already on the server, the user already asked: they
  were asked again) and failed the push, so the pull never ran either. A
  conflict was never counted as an attempt, so this repeated on every sync.
  Each conflict is now acknowledged as soon as it is resolved; one that
  throws is an `OperationFailedEvent`, counted like any other failure (not
  when it is environmental) and stuck once the budget is used up.
- **A full resync no longer sends operations a second time while a push of
  theirs is under way.** It shared its run with other full resyncs, but did
  not look at per-kind runs: with `pushOnEnqueue` the debounced push after a
  local write and the app's first `sync()` (a full resync on a new database)
  pushed the same, not yet acknowledged operations concurrently. It now waits
  for the per-kind runs that are under way; new ones join it.
- `SyncErrorEvent.phase` says where a failed run was. It was `SyncPhase.pull`
  for every failure of `sync()`/`fullResync()`, also when pushing failed.
- `dispose()` while a sync is running no longer fails that run with
  "Cannot add new events after calling close" (a `StateError`, outside the
  `SyncException` hierarchy, which also replaced the run's own error). The
  run finishes quietly. `sync()`/`fullResync()` on a disposed engine throw a
  `StateError` that says so.
- `sync()` on an engine without tables failed with "Bad state: No element"
  from the second call on.
- `startAuto()` dropped the future of every tick, so each failed one — all of
  them while the device is offline — surfaced as an unhandled asynchronous
  error (a "fatal" in most crash reporters). Failures are on `events`, where
  they always were.

### Changed

- `AcceptMerged`, `MergeInfo`, `PushNotFound`, `PushError` and
  `BatchPushResult` are declared with const primary constructors and are now
  `final`: they can no longer be extended or implemented outside the package
  (constructing and matching them is unchanged).
- Internal: `SyncEngine` is written with a primary constructor and lost about
  a third of its length — stuck-operation handling, the debounced
  push-on-enqueue and the run-reporting scaffold moved into their own
  classes, `SyncRunResult`/`PullStats` into `src/sync_run_result.dart` (still
  exported from the package). No API or behaviour change.

## [0.2.3] - 2026-09-20

### Fixed

- A queued **delete** that conflicts with an edit made elsewhere is resolved
  under `ConflictStrategy.autoPreserve` — the default — and `merge`: the
  server's version is kept (written back locally) and the delete is dropped.
  Both strategies answered `AcceptMerged`, which cannot be pushed for a
  delete, so the op was reported unresolved, never counted as an attempt,
  never became stuck, and was sent again by every sync, forever. A manual
  resolver that returns `AcceptMerged` for a delete gets the same treatment.
  `clientWins` / `lastWriteWins` still delete, `serverWins` still keeps.
- Stream queries on the sync tables are re-run when the library changes them.
  `ackOutbox`, `incrementOutboxTryCount`, `resetOutboxTryCount`,
  `deleteOutboxMeta`, `purgeOutboxOlderThan`, `resetAllCursors` and
  `clearSyncableTables` ran raw SQL without telling drift which table they
  touched, so after a successful sync `watchOutboxCount()` /
  `OutboxService.watchPendingCount()` / `watchStuckOutboxCount()` — and any
  `watch()` an app builds on `sync_outbox`, e.g. a per-item "synced / not sent
  yet" label — kept their old value until the app restarted. After
  `fullResync(clearData: true)` lists kept showing the wiped rows when the
  pull brought nothing.

## [0.2.2] - 2026-09-19

### Fixed

- **Being offline no longer parks the outbox.** `maxOutboxTryCount` (default
  5) counted every failed push, including "no network". After five sync
  attempts without a connection — 25 minutes with `startAuto()`'s default
  interval — every queued write was "stuck": `take()` skipped it from then on
  and it was never sent, not even once the connection was back, unless the app
  called `retryStuckOperations()`. An expired token (`401`) or a server outage
  (`5xx`) did the same. The budget is now only used up by failures that are
  about the operation: see "Changed".
  **Upgrade note:** operations parked by the old behaviour stay parked. If
  your app may have users in that state, call `engine.retryStuckOperations()`
  once after upgrading.
- The pull cursor keeps the microseconds of the server version
  (`sync_cursors.ts`; no schema change, cursors written by older versions are
  still read). Truncated to milliseconds it pointed just before the last row
  of a server with microsecond versions, so every later pull downloaded that
  row — and everything else within the same millisecond — again.
- Timestamps between 1966 and 1973 survive the outbox and the cursor table:
  their microsecond value is below the threshold that tells microseconds from
  the milliseconds older versions wrote, so e.g. a base version of
  `1970-01-01T00:00:05Z` (a legacy row whose `updated_at` was defaulted) came
  back as `01:23:20`. Such values are now stored as milliseconds.

### Changed

- A failed push only counts against an operation's retry budget when the
  failure is about the operation: a `4xx` other than `401`, `403`, `408`,
  `425`, `429`, or an error without a status. No network, timeouts, `401` /
  `403`, `408` / `425` / `429` and any `5xx` leave `try_count` alone. They are
  still reported — `OperationFailedEvent` (now with `willRetry: true`),
  `SyncStats.errors`, `last_error` / `last_tried_at` in `sync_outbox_meta`.
- `SyncErrorInfo.fromError` classifies a bare `TimeoutException` as `network`,
  and `408` / `425` / `429` as `retryable`.

### Added

- `SyncErrorInfo.isEnvironmental`: whether a failure describes the conditions
  an operation was sent under rather than the operation.
- `recordOutboxFailures(..., countAttempts: false)` /
  `OutboxService.recordFailures(..., countAttempts: false)`: store the last
  error without counting an attempt.

## [0.2.1] - 2026-09-19

### Added

- Indexes on `sync_outbox`: `(kind, ts)`, `(ts)` and `(kind, entity_id)`.
  The engine reads the queue once per batch and updates it once per pushed
  op; without an index each of those statements scanned — and sorted — the
  whole queue, so draining N ops cost N². With 20 000 queued ops, taking a
  batch drops from 9.4 ms to 0.09 ms and re-basing an entity from 6.3 ms to
  0.16 ms (native SQLite).
  **What you need to do:** re-run `build_runner`, so your generated database
  lists the indexes and new installations create them. Databases that already
  exist need no migration: `SyncEngine` creates the indexes before its first
  sync. They are declared `IF NOT EXISTS`, so a `Migrator.createIndex` for
  them in your own migration is harmless too. If you verify your schema after
  migrations (`validateDatabaseSchema`), call the new
  `SyncDatabaseMixin.ensureSyncIndexes()` in `onUpgrade`.
- `SyncDatabaseMixin.ensureSyncIndexes()`: creates the outbox indexes on a
  database that does not have them; safe to call at any time.
- `SyncDatabaseMixin.rebaseQueuedOutboxOps` / `OutboxService.rebaseAll`:
  `rebaseOutboxOps` for many entities at once; only the ones that still have
  ops queued are touched.
- `parseServerTimestamp` is public: how the engine reads a server timestamp
  (a value without a zone designator is UTC), for transports to use.

### Changed

- `PushService` applies a pushed batch to the local database in **one
  transaction**: the rows the server returned, the acknowledgement, the
  failure counters and the re-base of what is still queued. It used to be one
  implicit transaction per statement (52 commits for a batch of 25), and a
  crash in between left rows written back whose ops were still queued.
  `OperationPushedEvent`, `OperationFailedEvent` and `PushBatchProcessedEvent`
  are emitted after that transaction, so a listener sees the outbox and the
  local rows as the event describes them. After a batch only the entities
  that still have ops queued are re-based (one lookup instead of one `UPDATE`
  per pushed op).
- `recordOutboxFailures` writes the metadata of all failed ops in one batched
  statement.
- `SyncEntityWriter.replaceAndEnqueueDiff` calls your `toJson` once per
  entity (it serialized the new entity twice), and payloads are no longer
  wrapped in a `CastMap`.
- On the web the push no longer reads the local row of every op: it was
  looking for sub-millisecond digits a browser `DateTime` cannot hold.

### Fixed

- A pull no longer ends at an empty page that names a next page. Servers that
  filter after paginating (row-level permissions, a DynamoDB
  `FilterExpression`) return such pages; the rows behind them were never
  downloaded, and since the cursor did not move every later sync stopped at
  the same place. The token is followed; a token that repeats, or more than
  32 empty pages in a row, ends the pull.
- A transport that returns no result for an op it was given no longer keeps
  `pushAll` pushing that op in a loop: the op counts as failed
  (`TransportException`, `tryCount` + 1) and the push ends. A result for an
  op that was not part of the batch still throws, now naming the op id.

## [0.2.0] - 2026-09-19

### Breaking

- The minimum Dart SDK is now **3.13** (was 3.7).
- `ConflictUtils.preservingMerge` — and therefore the default
  `ConflictStrategy.autoPreserve` — now treats a field that is listed in
  `changedFields` and is `null` locally as a deliberate clear: the merged
  result contains `null`. It used to keep the server's old value, silently
  undoing the user's edit. Without `changedFields` the server value is still
  preserved.

### Added

- `SyncDatabaseMixin.rebaseOutboxOps` / `OutboxService.rebase`: re-base the
  queued ops of one entity onto a version the server reported.
- `ConflictResolutionResult.serverData`: the entity as the server holds it
  after a resolved conflict.
- Add opt-in `pushOnEnqueue` config (default `false`). When enabled, every
  outbox enqueue schedules a debounced per-kind auto-push (debounce window
  configurable via `enqueuePushDebounce`, default 250ms). Combines with the
  per-kind sync locks: rapid writes for one kind coalesce into a single
  push; different kinds push in parallel. Useful for apps that want
  low-latency reads on the server side without polling.

### Changed

- Per-kind sync locks: concurrent `sync()` calls with disjoint `pullKinds`/`pushKinds`
  now run in parallel; same-kind concurrent calls coalesce as before. Full-resync
  gating unchanged — a full resync still serialises all concurrent callers onto a
  single `_fullResyncFuture`.
- All-final classes (ops, sync events, services, `PullPage`, …) are annotated
  `@immutable` and have `const` constructors. Adds a dependency on `meta`.
- Constructors use private named parameters (`this._db`); call sites keep the
  public names (`db:`), so nothing changes for callers.
- Dependencies: `drift` ^2.35.0.

### Changed — how the base version of an op is determined

- The `baseUpdatedAt` you pass to `replaceAndEnqueue` & co. is authoritative
  again. Since 0.1.x the engine replaced it, right before dispatch, with the
  local row's `updated_at`. That column belongs to the app: stamping it with
  "now" on edit — as most apps and this repo's examples do — made **every**
  edit a conflict, and after a pull had stored another client's write there a
  real conflict was silently swallowed (the queued edit overwrote it). Pass
  the `updatedAt` of the entity as it was **before** the edit.
- The stale-base problem that replacement was solving is now fixed where the
  version is learned: after a successful push (or a resolved conflict) the
  `updated_at` of the row the server returned is written into the base of
  the entity's remaining queued ops. Servers must return the saved record for
  this to work.
- Ops of one entity are pushed one per batch, oldest first, and never past
  one that failed. Two quick edits no longer need `pageSize: 1` to avoid a
  stale-base conflict, and a transport with `pushConcurrency > 1` can no
  longer race ops of the same entity.
- After a conflict is resolved by a force push, the row the server returned
  is written to the local table (it used to be the merged data, which still
  carried the version it replaced, so the next edit conflicted again).
- `sync_outbox.base_updated_at` stores **microseconds** (it truncated to
  milliseconds, which never equals a microsecond `updated_at`). No schema
  change: rows written by older versions are still read correctly.
- Upgrade note: ops already queued with a base that went stale under the old
  behaviour may be reported as a conflict once; your strategy resolves it.

### Fixed

- Every edit of a synced entity was rejected as a conflict when the app
  stamps `updatedAt` on edit (see "Changed" above).
- Outbox ops enqueued within the same millisecond are returned in insertion
  order (`ORDER BY ts, rowid`); ties used to be unordered.
- `PushService.pushAll` no longer spins forever when a conflict stays
  unresolved (e.g. `ConflictStrategy.manual` with `DeferResolution`, or a
  `forcePush` that keeps conflicting). The operation was neither acked nor
  counted as a failure, so the push loop re-took and re-pushed it without end:
  `sync()` never returned and the server was hit continuously. The loop now
  stops after such a batch and the operation is retried by the next sync.
- List merge no longer duplicates items that have no `id`: equal, separately
  decoded maps were compared by identity and appended again on every conflict
  (a one-item list grew to 2, 4, 8, 16 …).
- The pull cursor reads a server timestamp without a zone designator
  (`2024-01-01T10:00:00`) as UTC. It was parsed as device-local time; west of
  UTC the cursor jumped ahead and rows in the gap were skipped until the next
  full resync.
- A pulled item without any id (`id` / `ID` / `uuid`) now throws
  `ParseException` instead of persisting the cursor id `"null"`.

## [0.1.2] - 2026-02-13

### Added

- DX sugar for outbox ops:
  - `UpsertOp.create(...)` and `DeleteOp.create(...)` auto-generate `opId` and UTC timestamps
- High-level write helpers:
  - `SyncWriter` and typed `SyncEntityWriter<T>` for atomic "local write + enqueue"
  - `SyncDatabaseDx` extension one-liners (`insertAndEnqueue`, `replaceAndEnqueue`, `enqueueDelete`, `writeAndEnqueueDelete`)
- `ChangedFieldsTracker` helper to reduce mistakes with `changedFields`
- `SyncRepository` base class for common CRUD patterns

### Changed

- `SyncableTable<T>` can derive `id` / `updatedAt` via `toJson` fallback (recommended to still pass `getId` / `getUpdatedAt`)

## [0.1.1] - 2025-01-27

### Fixed

- Fixed modular generation compatibility for Drift databases
- Improved code examples in documentation

### Documentation

- Updated README with complete model examples including `@JsonSerializable`
- Fixed import statements for modular generation (`import` instead of `part`)
- Added missing dependencies (`json_annotation`, `json_serializable`) to installation guide
- Improved conflict resolution examples with proper `switch` expression

## [0.1.0] - 2024-11-27

### Added

- Initial release
- `SyncEngine` for push/pull synchronization with conflict resolution
- `SyncDatabaseMixin` for Drift database integration
- `SyncColumns` mixin for syncable tables (adds `updatedAt`, `deletedAt`, `deletedAtLocal`)
- `SyncableTable<T>` registration for entities
- Conflict resolution strategies:
  - `autoPreserve` (default) - smart merge preserving all data
  - `serverWins` - server version wins
  - `clientWins` - client version wins with force push
  - `lastWriteWins` - latest timestamp wins
  - `merge` - custom merge function
  - `manual` - manual resolution via callback
- `TransportAdapter` interface for custom transports
- Outbox pattern for offline-first operations
- Cursor-based pagination for incremental sync
- Full resync support with configurable intervals
- Events stream for UI integration and monitoring
- `SyncStats` for sync operation statistics

