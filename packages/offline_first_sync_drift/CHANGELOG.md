# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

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

### Changed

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

### Fixed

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

### Changed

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

