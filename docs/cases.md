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
now", "Get changes"), the automatic sync, a change sent right after it was made, a live update — over
socket.io, "Live update (socket.io)" — a retry, the app back on screen ("Back on screen"), the network
back ("The network is back") — what it
sent and received, how long it took. A row opens the run's sheet
(`/app/sync-log/<run>`): the run's cause and counts, then **a page per record it touched**, turned
with the arrows, a swipe or ← →. A page tells the record in words and, field by field, what each side
had, what it is now, **who won and why**.

The engine runs every kind on its own (one `runId` per kind, `SyncRunStarted` / `SyncCompleted`); the
log groups the runs it starts together with the same `SyncTrigger` into one. What the events carry
only with `SyncConfig(eventsCarryRows: true)`, which the demo leaves off — what was sent, what came
back — and what they never carry — the row a pull stores over — the log reads from the sync's
traffic (`SyncWire`) and the outbox (`OutboxEntry`).

Every record says **which device wrote it**: `device_id`, which the app stamps on each local write
and the server keeps from the request's `X-Device-Id` — a tombstone, the device that deleted it. So a
page says "changed by device B", "meanwhile the Lab's other device had deleted this todo". The Lab's
buttons act as another device of yours, `LAB`; a change of the server's own is `SERVER`.

## Tables

Every table these cases change is on the **Tables** page (`/app/tables`, from the Sync log's header, a
card of the Lab, and every case card that touches a table — "See the table"), row by row, grouped by
what it shows: **Conflicts** (`tags`, `preferences`, `progress`, `counters`), **Relations**
(`checklists` and their `checklist_items`), **Transport** (`readings`), **Writing** (`labels`). A row
says what it holds, when it was written and by which device, and — with the item's chip — whether it
waits to be sent. **Ask the server** shows what the server holds for it (a `GET`, read only, through
the session's client, with the user's token and the device's network switch) and whether it is what
this device has. The two buttons under a row change it here — through its table's repository, queued
and sent like a todo — or as the Lab's other device does on the server (`/simulate/edit`, stamped
`LAB`), so a conflict of each strategy can be made without leaving the page; after the sync, a row the
sync did something to says what, in the sync log's words ("name: the server's “team” kept; yours
“office” dropped"), with **See the run**. `?table=readings` opens the page at that table, and
`?run=all` runs its scenarios (R1–R5, W9, T1–T3).

## Conflicts

The session's engine syncs nine kinds, and each settles a conflict its own way
(`tableConflictConfigs`): the six below, one table per strategy; the `labels`, `checklists` and
`checklist_items` of the other cases merge field by field (`autoPreserve`).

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
- **Run it:** switch live updates off (the sync panel) — on, they pull the other device's change
  within a second, and the edit here meets no conflict. Then `/app/lab`, experiment 5 — "Another
  device edits a todo" — edit the same todo here and press **Send now**. The dialog asks.
- **The sync log shows:** one page: the edit sent, the other device's version, your answer, and field
  by field who won — "you changed it here — your choice keeps it"; "not changed here, but your choice
  takes this device's whole version: the Lab's other device's value is overwritten".
- **Code:** `example/docs_example/lib/features/sync/cubit/conflict_handler.dart`.

### C2 autoPreserve: the notes merge by themselves

- **Feature:** both versions are merged field by field — the fields this device changed from here,
  every other field from the server — and the result is written onto the server based on the version
  it was merged with.
- **API:** `ConflictUtils.preservingMerge`, `MergeInfo`, `UpsertOp.changedFields`.
- **Table / flow:** `notes`.
- **Run it:** switch live updates off (the sync panel), then `/app/lab`, experiment 5 — "Another
  device edits a note" (its body) — change the note's title here and press **Send now**.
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
- **Run it:** `/app/lab/cases`, clientWins: **Edit here** (`/app/lab/cases/preferences`: compact
  lists on), **Another device changes them** (dark theme, notifications off), **Send now**. The other
  way round, live updates pull the other device's change before the edit, and nothing conflicts.
- **The sync log shows:** every field "yours"; "The Lab's other device's change to theme and
  notifications is overwritten — the price of this strategy"; the forced push and its key.
- **Code:** `example/docs_example/lib/features/cases/data/case_sync.dart`.

### C5 lastWriteWins: a reading position, and the clocks

- **Feature:** the later write wins, whole — later by the clocks: the edit's time on the device that
  made it (`Conflict.localTimestamp`) against the server's time of its version
  (`Conflict.serverTimestamp`). A device whose clock runs behind loses with a later edit; one whose
  clock runs ahead wins with an earlier one.
- **API:** `ConflictStrategy.lastWriteWins`; the edit's time is the one it is queued with — the demo
  stamps it with a clock of its own, as far off as the card sets it (`localTimestamp:`; a writer can
  take a clock, `SyncWriter(clock:)`). The engine's clock (`SyncConfig(clock:)`) plays no part in the
  verdict. `TableConflictConfig.timestampField` names a field of the row to compare
  instead — `Conflict.localData[timestampField]` against `Conflict.serverData[timestampField]`,
  each read like a server timestamp; `null` (the default) keeps the clocks above.
- **Table / flow:** `progress` (`title`, `page`, `pages`).
- **Run it:** `/app/lab/cases`, lastWriteWins: set **This device's clock** — 2 h behind, on time,
  2 h ahead — then **Read 10 pages here**, **Another device turns 25 pages**, **Send now**. The edit
  here is the earlier one: behind or on time it loses, 2 h ahead it wins. To see a later edit lose,
  switch live updates off (the sync panel), press **Another device turns 25 pages** first, then
  **Read 10 pages here** with the clock 2 h behind, and **Send now**.
- **The sync log shows:** both times side by side and the verdict — "The server's is later, so its
  version wins, whole, and this edit is dropped", or "This device's is later … forced onto the
  server".
- **Mind:** an edit made while an earlier edit of the same row waits in the outbox folds into it and
  keeps its time; an edit queued behind a newer operation takes that one's time plus a millisecond
  (the outbox never goes backwards).
- **Code:** `example/docs_example/lib/features/cases/data/case_repository.dart`.

### C6 merge: a tally both devices add to

- **Feature:** the table's own merge function decides, field by field, and the result is written onto
  the server based on the version it was decided against. Each device counts in a slot of its own and
  the function keeps every slot's higher count: no increment is lost, where `serverWins` or
  `lastWriteWins` would drop one.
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
- **Run it:** start C1, and sign out while the dialog asks: the conflict is deferred. Sign in again:
  the session asks it again at once, in a run named "Unanswered conflicts"
  (`getUnresolvedConflicts`, `resumeConflicts`).
- **The sync log shows:** "Conflict — left for later: nobody decided".
- **Code:** `example/docs_example/lib/features/sync/cubit/conflict_handler.dart`.

## Writing and the outbox

### W1 a write and its operation in one transaction

- **Feature:** a local write and the operation that sends it are stored together, or neither is.
- **API:** `SyncWriter.forTable` → `insertAndEnqueue`, `writeAndEnqueueOp` (an edit, through the
  demo's `EditWriter`), `writeAndEnqueueDelete`.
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
- **API:** `SyncTrigger.auto`: the demo's automatic sync is a timer of its sync service's
  (`SyncService.setAutoSync`), whose runs carry that trigger; the engine's own timer,
  `SyncEngine.startAuto`, is not used (see L4).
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
- **The sync log shows:** "attempt 3 of 5", then "Stuck: out of attempts"; after **Retry** its count
  starts again at 1, and its next page says "The last attempt had failed (…)".
- **Code:** `example/docs_example/lib/features/sync/views/item_sync_sheet_view.dart`.

### W8 a forced push has a key of its own

- **Feature:** a resolution forced onto the server carries an idempotency key of its own, so a
  server that replays answers by key cannot replay the `409`.
- **API:** `X-Force-Update`, `X-Force-Delete`, `X-Idempotency-Key`.
- **Run it:** run C4.
- **The sync log shows:** "forced onto the server (X-Force-Update, key …:force:…)".
- **Code:** `example/docs_example/lib/features/sync_log/data/sync_wire.dart`.

### W9 giving up on edits never sent

- **Feature:** the edits that waited unsent too long are dropped from the outbox — the rows keep
  them, the server never gets them. Not routine cleanup: a queue that grew for a week holds a week of
  changes; a change the server keeps refusing is `dropStuckOperations`' (W7).
- **API:** `OutboxService.purgeOlderThan(threshold, kinds: {'labels'})`
  (`SyncDatabaseMixin.purgeOutboxOlderThan`) — one kind's edits alone, every kind's without
  `kinds`; the demo names each edit in its dialog (`getOutboxEntries(kinds:)`) before it gives
  them up.
- **Table / flow:** `labels` (`name`, `colour`, `note`).
- **Run it:** `/app/tables?table=labels`: an edit that waited a minute, then **Give up on edits older
  than a minute…** — a dialog (`/app/tables/purge`) names each edit that goes; scenario W9.
- **The sync log shows:** nothing — nothing is sent; the label's chip says **Given up here** (this
  device keeps its version, the server the older one — **Ask the server** shows it) until the
  server's next version of the row replaces it.
- **Code:** `example/docs_example/lib/features/tables/data/feature_repository.dart`.

## Pulling

### P1 many rows arrive page by page

- **Feature:** a pull asks for a page at a time; every stored page moves the cursor
  (`updatedSince` + `afterId`), so rows that share a timestamp are never skipped.
- **API:** `SyncConfig.pageSize`, `PullPage.nextPageToken`, the cursors, `PullPageProcessedEvent`.
- **Table / flow:** `tags`: the other device writes 1,200 at once (`POST /simulate/seed`). The demo
  asks for 50 rows a page (`SyncService.pageSize`; the engine's default is 500): small, so that its
  rows show the pages — 1,200 tags are 24 of them.
- **Run it:** `/app/lab/cases`, many pages: **Another device adds 1,200 tags**, **Get changes**. With
  live updates on, their wake is that pull: a "Live update" run shows the pages, and Get changes
  brings nothing more.
- **The sync log shows:** "Pulled page by page — tags: 50 × 24 · 3" (the 3 are the cases' own tags).
- **Code:** `example/docs_example/lib/features/cases/views/cases_lab_view.dart`.

### P2 an interrupted pull goes on where it stopped

- **Feature:** a pull cut off after a page has stored that page and moved its cursor; the next one
  asks for what follows. A full resync resumes the same way.
- **API:** the cursors, `SyncEngine.fullResyncRun` (resumable).
- **Table / flow:** `POST /simulate/fail_lists` with `{"kind": "tags", "after": 1, "requests": 2}`:
  only the tags' list requests count, the first goes through, and the next fails as often as the
  demo's transport tries it (twice: a single `503` would be retried away). A sync pulls every kind
  at once, so a cut not scoped to a kind lands on whichever request comes second.
- **Run it:** `/app/lab/cases`, many pages: **Cut after one page**, then **Another device adds 1,200
  tags**, then **Get changes** twice (with live updates on, the live update is the first pull).
- **The sync log shows:** the first run failed — "Stored before it failed — tags: 50"; the second
  asks from the cursor the first left (`afterId` = the last tag stored) and pulls the rest once.
- **Code:** `example/docs_example/lib/features/cases/views/cases_lab_view.dart`.

### P3 a delete elsewhere arrives as a tombstone

- **Feature:** a pull brings deleted rows with their `deleted_at`, so a delete reaches every device.
- **API:** `includeDeleted`, `deleted_at`.
- **Run it:** `/app/lab`, experiment 6, then **Get changes** — a "Live update" run with live updates
  on.
- **The sync log shows:** "Deleted by the Lab's other device".
- **Code:** `example/docs_example/lib/features/todos/data/todo_repository.dart`.

### P4 a row the app cannot read is skipped

- **Feature:** one unreadable row does not stop its kind: it is reported and skipped, the page is
  stored, the cursor moves on.
- **API:** `SyncConfig.skipInvalidPulledRows`, `ParseException` on `SyncErrorEvent` (a row the
  database refuses is a `DatabaseException`), counted in `PullStats.errors` and `SyncStats.errors`.
- **Run it:** `/app/lab/sync`, scenario K1-13.
- **The sync log shows:** nothing — scenario K1-13 runs an engine of its own on a scratch database,
  and prints "… 2 of 2 good rows arrived, the bad row was reported 3 time(s)". A pull of the
  session's own that meets such a row gets a "Skipped" page with the reason.
- **Code:** `example/docs_example/lib/features/lab/data/scenarios/sync_scenarios.dart`.

### P5 a full resync

- **Feature:** every row read again from the start of each kind: asked for, or due — the first sync
  of a database, then every seven days — and resumable.
- **API:** `SyncEngine.fullResync` / `fullResyncRun`, `SyncConfig.fullResyncInterval`,
  `FullResyncStarted(reason)`.
- **Run it:** the sync panel: **Full resync**. Or put the engine's clock a week ahead (`/app/lab`,
  experiment 17) and press **Sync now**: a full resync is due.
- **The sync log shows:** "Full resync", or "Sync · full resync" when it was due — a new user's first
  is due at the session's first pull: "Live updates connected · full resync" ("Pull at start · full
  resync" with live updates off); this device's own rows come back "Already as the server has it".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart`.

### P6 a pull over a change still queued here

- **Feature:** a row with a change queued here keeps this device's version: the pull does not store
  the server's version over it, and the queued change meets that version as a conflict at the next
  push.
- **API:** the pull (`CacheUpdateEvent.waiting`, `SyncDatabaseMixin.queuedEntityIds`), the outbox.
- **Run it:** edit a todo with the connection off, press "Another device edits a todo", switch on,
  press **Get changes** — not Send now.
- **The sync log shows:** the pulled row's page: "This device still had a change of it queued: …".
- **Code:** `example/docs_example/lib/features/sync_log/data/sync_wire.dart`.

## Relations

`checklists` and their `checklist_items`: the items reference their checklist with a foreign key
(`ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED`; the app's database turns `PRAGMA foreign_keys`
on) and are keyed on their place in it, `(checklist_id, position)`. The key is checked when a
transaction commits: the engine pulls every kind at once, and a page of items that commits before its
checklists is refused whole — its cursor stays, and the next sync reads it again — rather than losing
its rows one by one.

### R1 a pulled update keeps the children

- **Feature:** a row pulled over the one that is there is an upsert of it, never a delete and an
  insert: with foreign keys on, the delete would take the row's children along.
- **API:** the pull's `insertAllOnConflictUpdate`; `PRAGMA foreign_keys`; `REFERENCES … ON DELETE
  CASCADE`.
- **Table / flow:** `checklists` (`title`), `checklist_items` (`checklist_id`, `position`, `title`,
  `done`).
- **Run it:** `/app/tables?table=checklists`: **Add a checklist**, **Send now**, **Rename
  elsewhere**, **Get changes** (a "Live update" run with live updates on) — the three items stay. Scenario R1 measures the rowid, and what
  `INSERT OR REPLACE` would have done.
- **The sync log shows:** a Get changes run with the checklist received, "changed by the Lab's other
  device"; nothing of its items.
- **Code:** `example/docs_example/lib/database/tables/features.dart`.

### R2 a key of two columns

- **Feature:** a table keyed on two columns carries the id the server keys it on in its `id` column,
  and the engine finds a row by that column.
- **API:** `SyncableTable.entityIdColumn`.
- **Table / flow:** `checklist_items`, keyed on `(checklist_id, position)`; its `id` is
  `<checklist>:<position>`.
- **Run it:** `/app/tables?table=checklists`: tick an item here, tick another elsewhere, **Send
  now**, **Get changes**; scenario R2.
- **The sync log shows:** the item's page names it `checklist_items/<checklist>:<position>`.
- **Code:** `example/docs_example/lib/features/tables/data/feature_sync.dart`.

### R3 a delete that takes the children along

- **Feature:** deleting a checklist tombstones its items on the server; one pull brings every
  tombstone, and a restore writes them back over their tombstones.
- **API:** tombstones (`deleted_at`, `includeDeleted`); the backend's cascade
  (`tombstoneChecklistItems`).
- **Run it:** `/app/tables?table=checklists`: **Delete elsewhere**, **Get changes** (a "Live update"
  run with live updates on) — the checklist and its items are tombstones; **Restore**, **Send now**;
  scenario R3.
- **The sync log shows:** a pull with deletions: "Deleted by the Lab's other device", the checklist
  and each item.
- **Code:** `example/backend/lib/api/features_api.dart`.

### R4 a first pull after many deletions

- **Feature:** a device that pulls a kind for the first time stores the live rows alone: a tombstone
  of a row it never had deletes nothing here, so it is neither stored nor counted as a deletion
  (`CacheUpdateEvent.unknownDeletes` counts them).
- **API:** tombstones (`deleted_at`, `includeDeleted`); the lists' `deleted_at` filter.
- **Run it:** `/app/tables?table=checklists`, the page's scenarios: R4 — another device writes 100
  checklists and deletes 90; a device of its own pulls them for the first time.
- **The sync log shows:** "R4 PASS — … received 100 rows: 10 live, 0 tombstone(s) of rows it never
  had stored; a list shows 10."
- **Code:** `example/docs_example/lib/features/lab/data/scenarios/table_scenarios.dart`.

### R5 a tombstone the server purged

- **Feature:** a delete whose tombstone the server forgot before this device pulled never arrives:
  the row stays here, live, until a full resync that clears the tables.
- **API:** `SyncService.fullResync(clearData: true)`; the backend's `/simulate/purge_tombstones`.
- **Run it:** switch live updates off (the sync panel) — on, the delete wakes this device and its
  pull brings the tombstones before the server forgets them. Then `/app/tables?table=checklists`:
  **Delete elsewhere**, **The server forgets its tombstones**, **Get changes** — the checklist stays;
  **Full resync, every table cleared first** — it goes. Scenario R5.
- **The sync log shows:** the Get changes run receives nothing; the full resync's run reads every
  kind again.
- **Code:** `example/backend/lib/services/simulation_service.dart`.

## Transport

`readings`: measurements, written once. Batch push and push concurrency are settings of the
transport, and an engine has one transport: the readings have an engine of their own, made for a send
over the same database with `RestTransport(enableBatch: true, pushConcurrency: 2, batchSize: 25)`.
The session's engine does not know the kind, and the readings are queued without waking it, so it
never sends them one by one. That engine only sends: a pull could run into the full-resync gate,
whose markers are the database's. Another device's readings arrive over the backend's socket.io feed
(L6), pulled by an engine of their own once this device has finished its full sync.

### T1 batch push

- **Feature:** the queued operations go out as `POST /batch` requests; the server answers each
  operation on its own, so a refused one is refused alone.
- **API:** `RestTransport(enableBatch: true, batchSize:)`; the backend's `POST /batch`.
- **Run it:** `/app/tables?table=readings`: **Add 20, two out of range**, **Send the readings** —
  one request; the two refused rows say "Refused 1 of 5". Scenario T1.
- **The sync log shows:** nothing — the readings are not the session's engine's; the table's "The
  last send" counts the requests and the operations.
- **Code:** `example/docs_example/lib/features/tables/data/readings_sync.dart`.

### T2 push concurrency

- **Feature:** batch requests — or single ones — go out a few at a time, never more than
  `pushConcurrency` in flight.
- **API:** `RestTransport(pushConcurrency:)`.
- **Run it:** `/app/tables?table=readings`, scenario T2: sixty readings, batches of ten.
- **The sync log shows:** "at most 2 at a time" in the table's last send.
- **Code:** `example/docs_example/lib/features/tables/data/readings_sync.dart`.

### T3 Retry-After

- **Feature:** a `429` or a `5xx` that says how long to wait is sent again after that long — at
  least `backoffMin` — not after the transport's own backoff. A wait longer than `backoffMax` fails
  the request at once, carrying it (`TransportException.retryAfter`), and with
  `SyncConfig.pushOnEnqueue` the engine's retry comes back no sooner.
- **API:** `RestTransport` (`Retry-After` in seconds or as an HTTP date); `/simulate/throttle`.
- **Run it:** `/app/tables?table=readings`: **Answer the next send 429**, **Send the readings** —
  their chips say "Retrying at …"; scenario T3.
- **The sync log shows:** "1 answered 429, waited 2.00 s" in the table's last send.
- **Code:** `example/docs_example/lib/features/tables/data/readings_sync.dart`.

## Live updates

### L1 a change on another device arrives in a second

- **Feature:** the backend says which kind changed; the app pulls that kind.
- **API:** `SocketWakeListener.channel`, `WebSocketWakeChannel`, `SyncTrigger.wake`.
- **Run it:** open another device beside this one — **New device** in the window's title bar (or in
  the tab strip's "+"), two windows on one page — sign in there as the same user, and change a todo
  there; a second browser tab with `?device=B` works the same way.
- **The sync log shows:** a run named "Live update".
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

### L2 a burst of changes is one pull

- **Feature:** wakes are collected for a moment (`debounce`, 300 ms), then one pull runs per kind;
  wakes that arrive during it cause exactly one more.
- **API:** `SocketWakeListener.channel(debounce:)`, `onWakeEvent` — called once per kind and burst,
  with the `WakeEvent` of its wakes.
- **Run it:** with live updates on, `/app/lab/cases`, a burst: **Another device makes 5 changes**.
- **The sync log shows:** one or two "Live update" runs for the five rows — not five.
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

### L3 a reconnect catches up

- **Feature:** after every (re)connect one pull of every kind catches up on what was missed.
- **API:** the listener's `catchUp`.
- **Run it:** switch the connection off and on again (`/app/lab`, experiment 1).
- **The sync log shows:** a run named "Live updates connected" — "what may have changed while they
  were not listening is pulled — perhaps nothing" — of every kind.
- **Code:** `example/docs_example/lib/features/sync/cubit/live_updates.dart`.

### L4 back on screen, the app catches up

- **Feature:** while the app is off screen its automatic sync waits; when it is back, one sync
  catches up on what it missed — it sends what waited here and pulls what changed elsewhere — and the
  automatic sync starts again after it. A glance away — the window unfocused (`inactive`), the app
  switcher — is still on screen and costs nothing.
- **API:** `AppLifecycleSyncHandler(engine:, onPause:, onResume:)`, a `WidgetsBindingObserver`:
  `onResume` is the demo's own catch-up, a sync named for its cause (`SyncTrigger.auto`); `onPause`
  pauses the demo's automatic sync. No `autoSyncInterval`: the demo's automatic sync is a timer of its
  sync service's, not `SyncEngine.startAuto`, so the service pauses and restarts it itself. In a
  second tab of the same device the catch-up is asked of the tab that runs the sync.
- **Table / flow:** `tags`: the Lab's other device adds one while the app is away.
- **Run it:** `/app/lab/cases`, back on screen: **Take the app away and back** — the app is taken off
  screen through the binding (`WidgetsBinding.handleAppLifecycleStateChanged`: inactive, hidden), the
  other device adds a tag, and a moment later the app is back (inactive, resumed). Live updates are
  off for the moment, so no wake brings the tag first. Switching to another browser tab and back does
  the same for real. Scenario L4 (`/app/lab/sync?run=L4`).
- **The sync log shows:** a run named "Back on screen" — "The app came back on screen, and caught up
  on what it missed while it was away: it sent what was queued and pulled what changed, of todos,
  notes, …" — with the tag received, "New from the Lab's other device".
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart` (`_wentOffScreen`,
  `_cameBackOnScreen`, `_catchUp`).

### L5 the network is back, the app catches up

- **Feature:** when the network returns after a loss, one sync catches up on what was missed. A
  change of network with no loss before it — Wi-Fi to mobile data — costs nothing. A connection is a
  hint, not a promise that the server can be reached: the sync finds out.
- **API:** `NetworkSyncHandler(engine:, connectivity:, onReconnect:)` over connectivity_plus's
  `Connectivity` (on the web `navigator.onLine` and the `online` / `offline` events): `onReconnect` is
  the demo's own catch-up, a sync named for its cause (`SyncTrigger.auto`). The demo installs a
  `ConnectivityPlatform` of its own at bootstrap, over the plugin's: the plugin's network, and what
  the demo pretends.
- **Table / flow:** `tags`: the Lab's other device adds one while the network is down.
- **Run it:** `/app/lab/cases`, the network is back: **Drop the network and bring it back** — the
  demo's platform says the network dropped, the other device adds a tag, and the network is back;
  live updates are off for the moment. The Wi-Fi off and on, or DevTools → Network → Offline, does
  the same for real. The browser's network is every window's: every session on the page catches up.
  It is not the Lab's airplane switch (experiment 1), which is one device's and stops its requests.
  Scenario L5 (`/app/lab/sync?run=L5`).
- **The sync log shows:** a run named "The network is back" — "The network came back after it was
  lost, and the app caught up on what it missed meanwhile: it sent what was queued and pulled what
  changed, of …" — with the tag received.
- **Code:** `example/docs_example/lib/features/sync/cubit/sync_service.dart` (the handler),
  `example/docs_example/lib/core/demo_connectivity.dart` (the demo's network).

### L6 the readings, woken over socket.io

- **Feature:** the backend says every change on two feeds — `GET /ws`, a plain WebSocket, and the same in
  socket.io's shape on `/socket_io/` — and an app listens through whichever client it has. The demo's
  readings are woken over socket.io, through the wake listener's default channel: signed in with the
  user's token in the CONNECT's auth payload, `sync:wake` events that name the kind, the record and the
  device that wrote it. An engine of the readings' own pulls them — their sends stay the Tables page's
  batches (T1–T3) — and `/ws` keeps waking everything else. A wake of this device's own write pulls
  nothing; a refused sign-in is renewed and connected again at once, as on `/ws` (P28); every
  (re)connect catches up. Such a pull waits for this device's first full sync: the full resync's markers
  are the database's, and a pull of the readings alone would be taken for it.
- **API:** `SocketWakeListener.channel(channel: SocketIoWakeChannel(urlProvider:, pathProvider:,
  authProvider:), onWakeEvent:, catchUp:, onRefused:)`, `WakeEvent.onlyFrom`; the backend's
  `SocketIoFeed` — Engine.IO v4 and Socket.IO v5 over the websocket transport.
- **Table / flow:** `readings`: the Lab's other device writes one (`/simulate/seed`, stamped `LAB`).
- **Run it:** `/app/lab/cases`, the readings over socket.io: **Another device writes a reading** — `/ws`
  is off for the moment, so the wake that brings the reading can only be socket.io's. The sync panel's
  Live updates switch is socket.io's too, and so is the Lab's airplane switch (experiment 1). Scenario L6
  (`/app/lab/sync?run=L6`), which also has the feed's first sign-in refused (`/simulate/refuse_feed`).
- **The sync log shows:** a run named "Live update (socket.io)" — "The server said, over socket.io, that
  something changed elsewhere (a live update): it pulled what changed, of readings." — with the reading
  received, "Changed by the Lab's other device"; after the feed (re)connects, "Live updates connected
  (socket.io)".
- **Code:** `example/docs_example/lib/features/sync/cubit/socket_io_updates.dart` (the feed),
  `example/docs_example/lib/features/sync/cubit/sync_service.dart` (`_pullOverSocketIo`),
  `example/backend/lib/services/socket_io_feed.dart` (the server).

## Failures

### F1 no connection

- **Feature:** a failure that is not the change's fault costs no attempt: it waits, however long.
- **API:** `SyncErrorInfo.isEnvironmental`, `NetworkException`.
- **Run it:** `/app/lab`, experiment 1.
- **The sync log shows:** "Not sent: waiting … it costs no attempt".
- **Code:** `example/docs_example/lib/features/sync/data/switchable_client.dart`.

### F2 an expired sign-in

- **Feature:** a `401` is renewed once in the request and never counted against the change.
- **API:** `RestTransport(refreshToken:)` — the demo's is `UserCredentials.renewedAuthorization`,
  which signs in again; `AuthorizedClient` only carries the token for the attachments and the Lab,
  and passes a `401` on.
- **Run it:** `/app/lab`, experiment 2.
- **The sync log shows:** the attempt's HTTP 401, and that it costs nothing.
- **Code:** `example/docs_example/lib/features/session/data/user_credentials.dart`.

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
  one user's queued changes wait for them. The library holds the app to it: a database is claimed for
  the user it is first opened for, and refused to anybody else before a screen shows it or a sync
  sends its queue.
- **API:** one `SyncEngine` per user database; `SyncDatabaseMixin.claimSyncOwner` (the session's
  open path), `createRestSyncEngine(owner:)` (the session's engine), `DatabaseOwnerException`.
- **Run it:** `/app/lab/users`, scenarios U1–U12, SD-2 and SD-3 (`?run=all` runs them from a link).
  Each user there opens a database of their own, so the claim never refuses; a refusal reads on the
  sign-in "This device's data for bob belongs to alice, so it was not opened."
- **The sync log shows:** each user's log is their own.
- **Code:** `example/docs_example/lib/features/session/data/session.dart`.

The Users lab's scenarios switch between users made up for the run, through the app's own session
switch, on a device of their own (`SCENARIO`; the two-device ones add `SCENARIO2`) — nothing of the
signed-in user's is touched, and a run forgets its users. Each prints what it counted:

- U1 — another user's rows are neither listed nor found, even after a pull.
- U2 — a change made offline waits for its own user: another user's sync never sends it.
- U3 — switching back costs no pull: the user's database was kept.
- U4 — a token the server forgot: the refused request is sent again with a renewed one, in the same
  sync; no attempt is charged.
- U5 — an attachment is as private as its note: another user gets 404, and his index never has it.
- U6 — a switch during a slow sync waits for that run and no longer.
- SD-2 — forgetting a user with changes never sent: they are counted first ("1 new todo, 1 edited
  todo" — what the forget dialog has to name); the server is unchanged; the database is gone.
- SD-3 — signing out while a slow push fails (503 twice): no request for the change afterwards, none
  under the next user's token; back as the first user, it is still queued and goes out.
- U7 — a token that expires while an edit form is open: one sign-in renews it, the form keeps its
  draft, and the saved edit goes out with the new token.
- U8 — one user on two devices changes the same tag and tally: serverWins keeps the first device's
  tag, merge keeps both counts; after a pull both devices agree.
- U9 — switching A → B → A with live updates on: three sockets opened, two closed; no request with
  a closed session's token.
- U10 — forgetting a user while their slow sync runs: the run ends, nothing is sent with their token
  afterwards, the database is gone.
- U11 — a renewal on one device leaves the other device's token alone: 401s on the first only.
- U12 — forgotten on one device, the user's data stays on the other and on the server; signing in
  again brings it back with one pull.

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
- **API:** `SearchableTable.of(content:)`, `SearchConfig.isTransient` (the demo's
  `isTransientAttachmentFailure`: no connection, a timeout, `5xx`, `429`, `408`, `404` and `401` cost
  no attempt), `SearchConfig.contentTimeout`.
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

The Search lab's scenarios (`/app/lab/search`, or `?run=all`) run each on a scratch database of its
own, as a user made up for it; each prints what it measured:

- S1 — a row pulled with an older timestamp is still indexed, by a pass nobody asked for.
- S2 — one row the app cannot read is reported alone; the rest of its batch is indexed.
- S3 — an attachment that fails to download twice (503) costs no retry, and its text arrives.
- S4 — editing an article's section re-indexes the article.
- S5 — a delete made on another device takes the hit away with the pull.
- S6 — a thousand generated items: the marker word's hit count is exactly right.
- S7 — searching keeps answering while the index is rebuilt.
- S8 — the channels come from the data, and a `#tag` narrows the search.
- SR-1 — a kind whose index is damaged is left out and named (`SearchResults.failedKinds`; the
  search tab's status line: "Notes left out: their index is being repaired"); the others answer, and
  the next pass builds it again.
- SR-2 — a user switch at 30 % of a 10,000-row pass: the next user's index has none of the first's
  documents; back, the first user's pass goes on from where it was cut, not from zero.
- SR-3 — queries shorter than a trigram: with the app's setting (three letters) "r3" is not run —
  "Type at least 3 characters"; the package's `LIKE` fallback (`minQueryLength: 2`) finds "r3 alpha"
  and "r3 beta" from the titles. The app leaves the fallback off on purpose: it reads other columns and
  folds nothing.
- S9 — Turkish letters and accents fold both ways: "ışık", "isik", "ISIK" find "Işık" and "isik";
  "istanbul" finds "İstanbul"; "creme brulee" finds "Crème brûlée".
- S10 — rows written while the index is rebuilt: the rebuild takes some, the next pass the rest —
  the documents equal the items, the marker's count is exact.
- S11 — a watched search answers again when an attachment's text arrives after the query was typed.
- S12 — 10,000 hits paged 50 at a time: twenty pages, each under 50 ms, no id twice.

## Not here yet

### X1 what has no case yet

| Feature | API | Why there is no case |
|---|---|---|
| `412` / `428`, `If-Match` | `RestTransport(sendIfMatch:)` | the example backend compares `_baseUpdatedAt`; probe P10 puts a precondition-checking layer in front of it and proves both codes settle as conflicts |

## Probes

A probe is a scenario that *measures* an invariant of the stack — statements, transactions,
requests, timings, event counts — and prints every number it saw, PASS or FAIL. They run from
the Sync scenarios page (`/app/lab/sync`, or `/app/lab/sync?run=P4,P5`), and from
`test/e2e/lab_probes_e2e_test.dart` against the real backend. A probe that finds something wrong
is listed in `test/helpers/probe_findings.dart` with what its evidence says, and its test goes red
once the finding is fixed (P7, P12, P19, P36, P40, P43 and P44 were findings until they were). None
fails today.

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
- P30 — two engines on one database (the todos', the readings' batch engine made second) each send their own kinds, right after a write too: the todos' full resync leaves the refused reading queued, no `PUT /readings`.
- P31 — a damaged search index is its user's: with user A's notes table damaged, user B starts, indexes and searches as usual; A's search names the notes and the next pass builds them again; `simulateDamage` does the same without touching a table.
- P32 — the same edit on both sides settles itself: a todo ticked on another device and here, on the version before, is a 409 settled without a question and without a forced PUT, the row the server's; different titles are still asked about.
- P33 — one kind's old edits are given up alone: `purgeOlderThan(threshold, kinds: {'labels'})` takes the old label edits and their metadata in one transaction through `(kind, ts)`, and leaves the todos' and the newer label edit queued.
- P34 — a wake names the device that wrote the change: this device's write comes back as its own (`WakeEvent.onlyFrom`, no pull), another device's names that device (the real backend only).
- P35 — ids of every shape go there and back: one character, a thousand, `/`, `#`, `?`, `%`, spaces, accents, emoji with joiners, Hebrew, `...` — each request names exactly its id, another device pulls every one, and every delete reaches it.
- P36 — titles of every script go there and back: emoji with skin tones and joiners, Hebrew, Arabic, direction marks, zero-width spaces and a byte order mark inside a title, a combining accent, controls. Text a device cannot read back as it was written is refused by the writer, naming the field, and is on neither the server nor the other device: half an emoji (a lone surrogate: SQLite would keep U+FFFD on every device, the server what it was sent), a NUL (a browser reads the text back cut there) and a byte order mark at the start (decoding UTF-8 drops it on every device).
- P37 — a note of 5 MB is one PUT and arrives whole on another device.
- P38 — a page of 10,000 (the server cuts it to its 1,000 and names the next page) and a page of one: every row arrives once.
- P39 — the server forgets everything: an edit queued here creates its record again, a delete of a forgotten record is done, the record nobody touches stays on this device alone — until a full resync that clears the tables.
- P40 — a version the server cannot use: one from the future is a conflict. A finding of the demo's backend: one that is not a date (or not a string) is applied as if none had been sent.
- P41 — a write the server answered after the client gave up is stored once, under its idempotency key, and the next edit goes through on it (the real backend only).
- P42 — three devices of one user, two of them offline: each edit meets the newer version as a conflict and merges; a note deleted on one and edited on another comes back; all three end alike.
- P43 — a conflict answered in a dialog on one device after another device resolved it does not write over that resolution unseen: the answer is written based on the version the dialog showed, the server answers it with A's resolution, and B is asked again (a finding — C-3 of the core review — until the REST edge fixes of 2026-10-02: a resolution was a forced push without a version).
- P44 — one id created on two devices is a conflict, not a silent overwrite: a creation is sent with `If-None-Match: *`, and the server answers one over a live record `409` (a finding until the REST edge fixes of 2026-10-02).
- P45 — the search index keeps up while 1,000 rows are pulled fifty a page, a page every 40 ms: indexing passes run between the pages, and each row is found once.
