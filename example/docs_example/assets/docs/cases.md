---
sidebar_position: 13
description: Every feature of offline_first_sync_drift, its REST transport, the wake listener and search_engine as a case you can run in the demo, with what the sync log says of it and the code to read.
---

# Cases — every feature, one runnable example

A **case** is one feature of the sync packages, shown by something you can do in the demo and
explained by the demo's sync log. Each entry below says:

- **Feature** — what it does, in a sentence;
- **API** — the package API that does it;
- **Table / flow** — the data it runs on;
- **Run it** — the demo's URL and the steps;
- **The sync log shows** — what the run's sheet says;
- **Code** — the file of the demo to read.

The demo is the **Demo** section of this site (`/app`). Its **Cases** page (`/app/lab/cases`, from the
Lab) lists the same catalogue: the cases that run there are cards with their own buttons, the others
link to where they run — a Lab experiment, a scenario, the sync panel.

## How to read a run

Every sync is one row of the **Sync log** (`/app/sync-log`): what started it — you ("Sync", "Send
now", "Get changes"), the automatic sync, a change sent right after it was made, a live update, a
retry — what it sent and received, how long it took. A row opens the run's sheet
(`/app/sync-log/<run>`): the run's cause and counts, then **a page per record it touched**, turned
with the arrows, a swipe or ← →. A page tells the record in words and, field by field, what each side
had, what it is now, **who won and why**.

The engine runs every kind on its own (one `runId` per kind, `SyncRunStarted` / `SyncCompleted`); the
log groups the runs it starts together with the same `SyncTrigger` into one. What the events do not
carry — what was sent, the rows a pull stores over — the log reads from the sync's traffic
(`SyncWire`) and the outbox (`OutboxEntry`).

Every record says **which device wrote it**: `device_id`, which the app stamps on each local write
and the server keeps from the request's `X-Device-Id` — a tombstone, the device that deleted it. So a
page says "changed by device B", "meanwhile the Lab's other device had deleted this todo". The Lab's
buttons act as another device of yours, `LAB`; a change of the server's own is `SERVER`.

## Conflicts

The demo syncs six kinds with one engine, and each settles a conflict its own way
(`tableConflictConfigs`): one table per strategy.

| Kind | Strategy | Why this one |
|---|---|---|
| `todos` | `manual` — the dialog | the user decides |
| `notes` | `manual` with an automatic resolver: `autoPreserve`'s field merge, and an edit beats a delete | nothing to ask: fields merge |
| `tags` | `serverWins` | labels the team curates on the server |
| `preferences` | `clientWins` | this device's own settings |
| `progress` | `lastWriteWins` | a reading position: the latest write wins, by the clocks |
| `counters` | `merge`, a merge function of its own | a tally both devices add to |

Run the four new tables from the **Cases** page: press **Set up the cases** once — it makes three
tags, this device's preferences, a book and a tally, and sends them, so the other device has something
to change.

### C1 manual: the todos ask you

- **Feature:** a conflict is handed to the app, which asks the user and answers with a resolution.
- **API:** `ConflictStrategy.manual`, `SyncConfig.conflictResolver`, `AcceptServer` /
  `AcceptClient` / `AcceptMerged` / `DeferResolution`.
- **Table / flow:** `todos`.
- **Run it:** `/app/lab`, experiment 5 — "Another device edits a todo" — then edit the same todo
  here and press **Send now**. The dialog asks.
- **The sync log shows:** one page: the edit sent, the other device's version, your answer, and field
  by field who won — "you changed it here — your choice keeps it"; "not changed here, but your choice
  takes this device's whole version: the Lab's other device's value is overwritten".
- **Code:** `example/docs_example/lib/features/sync/cubit/conflict_handler.dart`.

### C2 autoPreserve: the notes merge by themselves

- **Feature:** both versions are merged field by field — the fields this device changed from here,
  every other field from the server — and the result is forced onto the server.
- **API:** `ConflictUtils.preservingMerge`, `MergeInfo`, `UpsertOp.changedFields`.
- **Table / flow:** `notes`.
- **Run it:** `/app/lab`, experiment 5 — "Another device edits a note" (its body) — then change the
  note's title here and press **Send now**.
- **The sync log shows:** "title: yours — you changed it here"; "body: server — changed by the Lab's
  other device, not here".
- **Code:** `example/docs_example/lib/features/sync/data/notes_conflict_policy.dart`.

### C3 serverWins: the tags the server keeps

- **Feature:** on a conflict the server's version replaces this device's edit, every field of it, and
  the queued edit is dropped.
- **API:** `TableConflictConfig(strategy: ConflictStrategy.serverWins)`.
- **Table / flow:** `tags` (`name`, `color`) — labels the team curates on the server.
- **Run it:** `/app/lab/cases`, serverWins: **Rename here**, **Another device renames it**, **Send
  now**.
- **The sync log shows:** "Conflict — the Lab's other device's version kept"; "name: server — you
  changed it here, but serverWins keeps the server's"; the row here reads "team".
- **Code:** `example/docs_example/lib/features/cases/data/case_sync.dart`.

### C4 clientWins: this device's preferences

- **Feature:** on a conflict this device's version is forced onto the server (`X-Force-Update`),
  every field of it — a change made elsewhere to another field is overwritten.
- **API:** `ConflictStrategy.clientWins`, `TransportAdapter.forcePush`, the force push's own
  `X-Idempotency-Key` (`{opId}:force:{fingerprint}`).
- **Table / flow:** `preferences` (`theme`, `compact`, `notifications`), one row per device.
- **Run it:** `/app/lab/cases`, clientWins: **Another device changes them** (dark theme,
  notifications off), **Edit here** (`/app/lab/cases/preferences`: compact lists on), **Send now**.
- **The sync log shows:** every field "yours"; "The Lab's other device's change to theme and
  notifications is overwritten — the price of this strategy"; the forced push and its key.
- **Code:** `example/docs_example/lib/features/cases/data/case_sync.dart`.

### C5 lastWriteWins: a reading position, and the clocks

- **Feature:** the later write wins, whole — later by the clocks: the edit's time on the device that
  made it (`Conflict.localTimestamp`) against the server's time of its version
  (`Conflict.serverTimestamp`). A device whose clock runs behind loses with a later edit; one whose
  clock runs ahead wins with an earlier one.
- **API:** `ConflictStrategy.lastWriteWins`; the writer's clock (`SyncWriter(clock:)`), the engine's
  (`SyncConfig(clock:)`). `TableConflictConfig.timestampField` is not read by the engine.
- **Table / flow:** `progress` (`title`, `page`, `pages`).
- **Run it:** `/app/lab/cases`, lastWriteWins: set **This device's clock** — 2 h behind, on time,
  2 h ahead — then **Read 10 pages here**, **Another device turns 25 pages**, **Send now**. Try it
  with the clock behind: your edit came later, and still loses.
- **The sync log shows:** both times side by side and the verdict — "The server's is later, so its
  version wins, whole, and this edit is dropped", or "This device's is later … forced onto the
  server".
- **Mind:** an edit made while an earlier edit of the same row waits in the outbox folds into it and
  keeps its time; an edit queued behind a newer operation takes that one's time plus a millisecond
  (the outbox never goes backwards).
- **Code:** `example/docs_example/lib/features/cases/data/case_repository.dart`.

### C6 merge: a tally both devices add to

- **Feature:** the table's own merge function decides, field by field, and the result is forced onto
  the server. Each device counts in a slot of its own and the function keeps every slot's higher
  count: no increment is lost, where `serverWins` or `lastWriteWins` would drop one.
- **API:** `ConflictStrategy.merge`, `TableConflictConfig.mergeFunction`.
- **Table / flow:** `counters` (`name`, `counts`: device → count).
- **Run it:** `/app/lab/cases`, merge: **+1 here**, **Another device +2**, **Send now**.
- **The sync log shows:** "counts: merged — computed by the merge function from both": "A 1" and
  "A 0 · LAB 2" became "A 1 · LAB 2".
- **Code:** `example/docs_example/lib/features/cases/data/case_sync.dart` (`mergeCounts`).

### C7 deleted here, changed elsewhere

- **Feature:** a delete based on an old version meets an edit; the merging strategies keep the edit
  (an edit beats a delete), the dialog asks.
- **API:** `Conflict.isDelete`, `DeleteOp`, `AcceptServer` / `AcceptClient`.
- **Table / flow:** `todos`, `notes`.
- **Run it:** `/app/lab`, experiment 9 — "Edit elsewhere, delete here" — then **Send now**.
- **The sync log shows:** "deleted: here yes, server no", and who won the row.
- **Code:** `example/docs_example/lib/features/sync/cubit/conflict_handler.dart`.

### C8 changed here, deleted elsewhere

- **Feature:** an edit meets a tombstone: the server answers with the deleted record, and the
  strategy decides whether the row comes back — see "An edit against a tombstone" in
  [Conflict Resolution](./conflict-resolution.md).
- **API:** `Conflict.isServerDeleted`, `Conflict.serverDeletedAt`.
- **Table / flow:** `todos`.
- **Run it:** switch the connection off (`/app/lab`, experiment 1), edit a todo, press "Another
  device deletes a todo" (experiment 6), switch the connection on and press **Send now**.
- **The sync log shows:** "meanwhile the Lab's other device had deleted this todo", and "deleted:"
  who won.
- **Code:** `example/docs_example/lib/features/sync_log/model/run_story.dart`.

### C9 a decision left for later

- **Feature:** a conflict nobody answers stays queued and asks again at the next sync — also after a
  restart.
- **API:** `DeferResolution`, `SyncEngine.getUnresolvedConflicts` / `resumeConflicts`,
  `OutboxEntry.hasUnresolvedConflict`.
- **Table / flow:** `todos`.
- **Run it:** start C1, and sign out while the dialog asks: the conflict is deferred, and the next
  **Send now** asks again.
- **The sync log shows:** "Conflict — left for later: nobody decided".
- **Code:** `example/docs_example/lib/features/sync/cubit/conflict_handler.dart`.

## Writing and the outbox

### W1 a write and its operation in one transaction

- **Feature:** a local write and the operation that sends it are stored together, or neither is.
- **API:** `SyncWriter.forTable` → `insertAndEnqueue`, `replaceAndEnqueue`, `writeAndEnqueueDelete`.
- **Run it:** switch the connection off (`/app/lab`, experiment 1) and add a todo: its chip says
  "Only on this device". Switch it on, press **Send now**.
- **The sync log shows:** "Created on the server", with the fields it was created with.
- **Code:** `example/docs_example/lib/features/todos/data/todo_repository.dart`.

### W2 edits coalesce into one operation

- **Feature:** edits of one row that no push has taken yet fold into its queued operation: three
  edits before a sync are one request, with every field any of them changed.
- **API:** `SyncWriter(coalesce: true)` (the default), `SyncDatabaseMixin.enqueueCoalescing`;
  `watchPendingPushCount` counts rows with changes waiting.
- **Run it:** `/app/lab`, experiment 7 — "Edit twice, then send".
- **The sync log shows:** one page, "Sent and accepted" — one request.
- **Code:** `example/docs_example/lib/features/sync/data/edit_writer.dart`.

### W3 the fields a change names

- **Feature:** every operation says which fields it changed: what a merge decides by, and what a
  queued edit keeps when it is re-based onto a newer version after a push or a resolution.
- **API:** `UpsertOp.changedFields`, `ChangedFieldsTracker`, `ChangedFieldsDiff`,
  `SyncDatabaseMixin.rebaseQueuedOutboxOps`.
- **Run it:** run C2: only the title is this device's change.
- **The sync log shows:** "This device changed title and sent that edit".
- **Code:** `example/docs_example/lib/features/notes/data/note_repository.dart`.

### W4 send right after every change

- **Feature:** every write starts a short timer; a burst of writes of a kind is one push.
- **API:** `SyncConfig.pushOnEnqueue`, `enqueuePushDebounce`, `SyncEngine.setPushOnEnqueue`,
  `SyncTrigger.enqueue`.
- **Run it:** the sync panel (the status pill): switch on "Send right after every change", then tick
  a todo.
- **The sync log shows:** a run named "Sent after a change".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### W5 automatic sync

- **Feature:** a timer runs a sync every interval while the app is open.
- **API:** `SyncEngine.startAuto`, `SyncTrigger.auto`.
- **Run it:** the sync panel: switch on automatic sync, pick an interval.
- **The sync log shows:** runs named "Automatic sync".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### W6 a failed send is retried by itself

- **Feature:** with push-on-change on, a send that failed for want of a connection is tried again,
  backing off from `backoffMin` to `backoffMax`.
- **API:** `SyncTrigger.retry`, `SyncConfig.backoffMin` / `backoffMax`, `OutboxEntry.nextAttemptAt`.
- **Run it:** switch on "Send right after every change", switch the connection off (`/app/lab`,
  experiment 1), tick a todo; switch the connection on.
- **The sync log shows:** runs named "Retry after a failure", until one gets through.
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### W7 a change the server keeps refusing gets stuck

- **Feature:** an operation refused for its own fault uses up its retry budget and is not sent any
  more, until it is retried or discarded; a failure that is not its fault costs nothing.
- **API:** `SyncConfig.maxOutboxTryCount`, `SyncEngine.getStuckOperations` /
  `retryStuckOperations` / `dropStuckOperations`.
- **Run it:** `/app/lab`, experiment 4: poison the first todo, edit it, press **Send now** five
  times; then **Retry** or **Discard** from its chip.
- **The sync log shows:** "attempt 3 of 5", then "Stuck: out of attempts", and after a retry "It had
  failed 5 times before".
- **Code:** `example/docs_example/lib/features/sync/views/item_sync_sheet_view.dart`.

### W8 a forced push has a key of its own

- **Feature:** a resolution forced onto the server carries an idempotency key of its own, so a
  server that replays answers by key cannot replay the `409`.
- **API:** `X-Force-Update`, `X-Force-Delete`, `X-Idempotency-Key`.
- **Run it:** run C4 or C6.
- **The sync log shows:** "forced onto the server (X-Force-Update, key …:force:…)".
- **Code:** `example/docs_example/lib/features/sync_log/data/sync_wire.dart`.

## Pulling

### P1 many rows arrive page by page

- **Feature:** a pull asks for a page at a time; every stored page moves the cursor
  (`updatedSince` + `afterId`), so rows that share a timestamp are never skipped.
- **API:** `SyncConfig.pageSize`, `PullPage.nextPageToken`, the cursors, `PullPageProcessedEvent`.
- **Table / flow:** `tags`: the other device writes 1,200 at once (`POST /simulate/seed`).
- **Run it:** `/app/lab/cases`, many pages: **Another device adds 1,200 tags**, **Get changes**.
- **The sync log shows:** "Pulled page by page — tags: 500 · 500 · 200".
- **Code:** `example/docs_example/lib/features/cases/views/cases_lab_view.dart`.

### P2 an interrupted pull goes on where it stopped

- **Feature:** a pull cut off after a page has stored that page and moved its cursor; the next one
  asks for what follows. A full resync resumes the same way.
- **API:** the cursors, `SyncEngine.fullResyncRun` (resumable).
- **Run it:** `/app/lab/cases`, many pages: **Cut after one page**, then **Another device adds 1,200
  tags**, then **Get changes** twice.
- **The sync log shows:** the first run fails after one page; the second pulls the rest.
- **Code:** `example/docs_example/lib/features/cases/views/cases_lab_view.dart`.

### P3 a delete elsewhere arrives as a tombstone

- **Feature:** a pull brings deleted rows with their `deleted_at`, so a delete reaches every device.
- **API:** `includeDeleted`, `deleted_at`.
- **Run it:** `/app/lab`, experiment 6, then **Get changes**.
- **The sync log shows:** "Deleted by the Lab's other device".
- **Code:** `example/docs_example/lib/features/todos/data/todo_repository.dart`.

### P4 a row the app cannot read is skipped

- **Feature:** one unreadable row does not stop its kind: it is reported and skipped, the page is
  stored, the cursor moves on.
- **API:** `SyncConfig.skipInvalidPulledRows`, `ParseException` on `SyncErrorEvent`.
- **Run it:** `/app/lab/sync`, scenario K1-13.
- **The sync log shows:** a "Skipped" page with the reason.
- **Code:** `example/docs_example/lib/features/lab/data/scenarios/sync_scenarios.dart`.

### P5 a full resync

- **Feature:** every row read again from the start of each kind: asked for, or due — the first sync
  of a database, then every seven days — and resumable.
- **API:** `SyncEngine.fullResync` / `fullResyncRun`, `SyncConfig.fullResyncInterval`,
  `FullResyncStarted(reason)`.
- **Run it:** the sync panel: **Full resync**. Or sign in as a new user and sync.
- **The sync log shows:** "Full resync", or "Sync · full resync" when it was due; this device's own
  rows come back "Already as the server has it".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### P6 a pull over a change still queued here

- **Feature:** the pull writes the server's version over the row; the queued change stays and meets
  it as a conflict at the next push.
- **API:** the pull's upsert, the outbox.
- **Run it:** edit a todo with the connection off, press "Another device edits a todo", switch on,
  press **Get changes** — not Send now.
- **The sync log shows:** "This device still had a change of it queued: the pull wrote … over the
  row here".
- **Code:** `example/docs_example/lib/features/sync_log/data/sync_wire.dart`.

## Live updates

### L1 a change on another device arrives in a second

- **Feature:** the backend says which kind changed; the app pulls that kind.
- **API:** `SocketWakeListener.channel`, `WebSocketWakeChannel`, `SyncTrigger.wake`.
- **Run it:** open the demo in a second tab with `?device=B` and change a todo there.
- **The sync log shows:** a run named "Live update".
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

### L2 a burst of changes is one pull

- **Feature:** wakes are collected for a moment (`debounce`, 300 ms), then one pull runs per kind;
  wakes that arrive during it cause exactly one more.
- **API:** `SocketWakeListener(debounce:)`, `onWake`.
- **Run it:** with live updates on, `/app/lab/cases`, a burst: **Another device makes 5 changes**.
- **The sync log shows:** one or two "Live update" runs for the five rows — not five.
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

### L3 a reconnect catches up

- **Feature:** after every (re)connect one pull of every kind catches up on what was missed.
- **API:** the listener's `catchUp`.
- **Run it:** switch the connection off and on again (`/app/lab`, experiment 1).
- **The sync log shows:** a "Live update" run of every kind after the reconnect.
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

## Failures

### F1 no connection

- **Feature:** a failure that is not the change's fault costs no attempt: it waits, however long.
- **API:** `SyncErrorInfo.isEnvironmental`, `NetworkException`.
- **Run it:** `/app/lab`, experiment 1.
- **The sync log shows:** "Not sent: waiting … it costs no attempt".
- **Code:** `example/docs_example/lib/features/sync/data/switchable_client.dart`.

### F2 an expired sign-in

- **Feature:** a `401` is renewed once in the request and never counted against the change.
- **API:** `RestTransport(refreshToken:)`, the app's `AuthorizedClient`.
- **Run it:** `/app/lab`, experiment 2.
- **The sync log shows:** the attempt's HTTP 401, and that it costs nothing.
- **Code:** `example/docs_example/lib/features/session/data/authorized_client.dart`.

### F3 a server that is down, or slow

- **Feature:** a `5xx` is retried with backoff; a request past its timeout is aborted and retried.
- **API:** `RestTransport(maxRetries, backoffMin, backoffMax, requestTimeout)`.
- **Run it:** `/app/lab`, experiments 3 and 8.
- **The sync log shows:** "It took 2 requests: … first, then a retry got through".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### F4 what a server can answer

- **Feature:** a `409` without the record is an error, not a conflict; an edit answered `404` stays
  queued; an id is always one URL segment.
- **API:** `PushConflict`, `PushNotFound`, `TransportException`.
- **Run it:** `/app/lab/sync`, scenarios K1-8, K2-48 and K1-4.
- **The sync log shows:** the scenarios' evidence.
- **Code:** `example/docs_example/lib/features/lab/data/scenarios/sync_scenarios.dart`.

## Users

### U1 a database per user on each device

- **Feature:** every user has a database of their own on each device: a switch costs no pull, and
  one user's queued changes wait for them.
- **API:** one `SyncEngine` per user database.
- **Run it:** `/app/lab/users`, scenarios U1–U5.
- **The sync log shows:** each user's log is their own.
- **Code:** `example/docs_example/lib/features/session/data/session.dart`.

## Search

### S1 every write indexed, whoever made it

- **Feature:** SQLite triggers queue every write — a pull, a resolution, this device — and the engine
  indexes it.
- **API:** `Searchable`, `SearchableTable.of`, `SearchEngine.results`.
- **Run it:** `/app/search`: search for a todo another device changed.
- **Code:** `example/docs_example/lib/features/search/data/app_search.dart`.

### S2 text that is not in the row

- **Feature:** a content callback downloads a note's attachment; failures are retried, and the
  document is never withheld.
- **API:** `SearchableTable.of(content:)`, `SearchRetryLater`, `SearchConfig.contentTimeout`.
- **Run it:** `/app/lab/search`: the attachments card; scenario S3.
- **Code:** `example/docs_example/lib/features/search/data/attachment_text.dart`.

### S3 rebuild, verify, stuck documents

- **Feature:** a rebuild is built beside the live index and swapped in; verify finds damage;
  documents that keep failing are stuck, and can be retried.
- **API:** `SearchEngine.rebuild` / `verify` / `optimize`, `getStuckDocuments`.
- **Run it:** `/app/lab/search`: Rebuild, Verify; the stuck card.
- **Code:** `example/docs_example/lib/features/lab/cubit/search_lab_runner.dart`.

### S4 scopes, #tags and foldings

- **Feature:** a search narrowed to channels by chips or `#tags`; `sehir` finds `şehir`, `igdir`
  finds `Iğdır`.
- **API:** `scopesOf`, `parseScopeTags`, `SearchConfig.foldings` / `queryVariants`.
- **Run it:** `/app/search`: `#destek sunucu`; `sehir`.
- **Code:** `example/docs_example/lib/features/search/cubit/search_cubit.dart`.

## Not here yet

### X1 what has no case yet

| Feature | API | Why there is no case |
|---|---|---|
| Batch push, push concurrency | `RestTransport(enableBatch:, pushConcurrency:)` | the example backend has no `/batch` |
| `Retry-After` | the transport's backoff | the example backend never sends it |
| socket.io wakes | `SocketWakeListener(...)` | the example backend speaks plain WebSocket |
| Lifecycle and network handlers | `AppLifecycleSyncHandler`, `NetworkSyncHandler` | the demo drives its engine through its own service |
| Composite keys, foreign-key children | `SyncableTable.entityIdColumn`, the pull's upsert | a schema of their own |
| Giving up on old edits | `OutboxService.purgeOlderThan` | destructive |
| Kinds that failed to search, short queries | `SearchResults.failedKinds`, `SearchConfig.minQueryLength` | not shown yet |
| `412` / `428`, `If-Match` | `RestTransport(sendIfMatch:)` | the example backend compares `_baseUpdatedAt` |

## Probes

A probe is a scenario that *measures* an invariant of the stack — statements, transactions,
requests, timings, event counts — and prints every number it saw, PASS or FAIL. They run from
the Sync scenarios page (`/app/lab/sync`, or `/app/lab/sync?run=P4,P5`), and from
`test/e2e/lab_probes_e2e_test.dart` against the real backend. None fails today; a probe that
finds something wrong is listed in `test/helpers/probe_findings.dart` with what its evidence says,
and its test goes red once the finding is fixed (P7, P12 and P19 were findings until they were).

- P1 — the outbox is read through its indexes, also on a database created before them.
- P3 — a pushed batch costs two commits: marked as taken, written back.
- P4 — a pull page is one transaction (rows + cursor); a table watch fires once per page.
- P5 — 5 edits of one row are 1 op and 1 PUT; `coalesce: false` is 5 ops, 5 PUTs in 5 batches.
- P6 — writes inside the debounce push themselves as one run (`enqueue`), also from inside the caller's transaction.
- P7 — an edit made while its row is in flight is its own op, sent next, and shown all along.
- P8 — a 422 costs one attempt per sync until stuck; a 503 is retried on the backoff at no cost; times come from `SyncConfig.clock`.
- P9 — an expired token costs one renewal and one request; a refused renewal fails the sync as `SyncException`, outbox intact.
- P10 — 412/428 are conflicts resolved by the table's strategy: one PUT and one forced PUT.
- P11 — a full resync pages once, commits page by page, bookkeeping in transactions, last-resync time written once.
- P12 — a delete is one DELETE and the row stays hidden, also after a push-only sync.
- P13 — a whole `sync()` writes nothing outside a transaction.
- P14 — every run is started and completed once under its runId; batch and conflict events match the counters.
- P15 — watches fire at most once per commit during a 25-op push.
- P16 — a `sync()` during a `sync()` joins it: one run's requests, the same stats.
- P17 — a 25-op push stays within 25 + 15 statements.
- P18 — search: 1000 documents in one transaction, the MATCH uses the FTS index, 10 000 rows searched in under 50 ms.
- P19 — rows written in the same millisecond all arrive through small pages (the real backend only).
- P20 — discarding a stuck edit hands the row to the edit queued behind it: a plain PUT on the server's version, no 409, without the discarded edit.
- P21 — an edit made after a failed send is based on the server's version, not on this device's own write time.
- P22 — a new device's first pull stores the rows that are there, not the tombstones of rows it never had, and counts no deletions for them.
- P23 — a run that fails ends with a `SyncErrorEvent` naming its `runId` and kind, not a `SyncCompleted`.
- P24 — with `eventsCarryRows` the events carry the pushed row, the server's answer and a pulled page's rows; a `merge`-strategy merge is a `DataMergedEvent`.
- P25 — the outbox an app watches is read through its indexes: one row's entries through (kind, entity_id), one kind's through (kind, ts) without a sort.
- P26 — a 503 with `Retry-After: 2` is sent again no sooner than 2 s later, at no attempt's cost (a layer adds the header: the demo backend sends none).
- P27 — a token that expires between two pages of a pull costs one renewal and the refused page again, not the pull.
- P28 — live updates refused for an expired sign-in (4401) renew it through `onRefused` and reconnect at once (the real backend only).
- P29 — a wake during a full resync joins it (no pull beside its pages) and pulls its kind once more after it when the resync had pulled that kind already.
