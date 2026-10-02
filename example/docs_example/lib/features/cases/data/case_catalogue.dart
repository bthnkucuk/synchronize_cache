import 'package:flutter/foundation.dart' show immutable;

/// A family of cases: one part of the sync packages.
enum CaseFamily {
  conflicts('Conflicts', 'One table per strategy, and the rest of a conflict'),
  outbox(
    'Writing and the outbox',
    'What a local write queues, and how it goes',
  ),
  pulling('Pulling', 'Pages, cursors, tombstones, full resyncs'),
  relations(
    'Relations',
    'A parent and its children: a foreign key, a key of two columns, a '
        'delete that cascades, tombstones',
  ),
  transport(
    'Transport',
    'Batches, push concurrency, and the server\'s Retry-After',
  ),
  live(
    'Live updates',
    'The wake listener: the backend\'s /ws, the app back on screen, the '
        'network back, socket.io',
  ),
  failures('Failures', 'What fails, what waits, what costs an attempt'),
  users('Users', 'A database per user on each device'),
  search('Search', 'search_engine over the same tables'),
  missing('Not here yet', 'Features without a case, and why');

  const new(this.title, this.subtitle);

  final String title;
  final String subtitle;
}

/// Where a case is run in the demo.
enum CasePlace {
  /// On the Cases page itself: a card with its own buttons.
  here,

  /// A card of the Lab: an experiment, by its number.
  experiment,

  /// The Sync scenarios page: a scenario, by its id.
  syncScenarios,

  /// The Users lab.
  usersLab,

  /// The Search lab.
  searchLab,

  /// The Search tab.
  searchTab,

  /// The sync panel (the status pill).
  syncPanel,

  /// The Tables page: a table's section, by its kind, and the page's
  /// scenarios.
  tables,

  /// Nowhere: the case says why.
  nowhere,
}

/// One case of the catalogue: a feature of the sync packages, the API that
/// does it, where it runs in the demo, what the sync log's run says about
/// it, and the code to read — `docs/cases.md` tells the same, under
/// [heading].
@immutable
final class SyncCase {
  const new({
    required this.id,
    required this.family,
    required this.title,
    required this.feature,
    required this.api,
    required this.place,
    required this.steps,
    required this.log,
    required this.code,
    this.at,
  });

  /// `C3`: the family's letter and a number — stable, for links.
  final String id;
  final CaseFamily family;
  final String title;

  /// What the feature does, in a sentence.
  final String feature;

  /// The package API it demonstrates.
  final String api;
  final CasePlace place;

  /// The experiment's number or the scenario's id, for [place]s that have
  /// one.
  final String? at;

  /// How to run it, in words.
  final String steps;

  /// What the sync log shows of it.
  final String log;

  /// The file to read.
  final String code;

  /// Its heading in `docs/cases.md`.
  String get heading => '$id $title';
}

/// Every case, in the order of `docs/cases.md`.
const syncCases = <SyncCase>[
  // --- Conflicts
  SyncCase(
    id: 'C1',
    family: CaseFamily.conflicts,
    title: 'manual: the todos ask you',
    feature:
        'A conflict is handed to the app, which asks the user and answers '
        'with a resolution.',
    api:
        'ConflictStrategy.manual, SyncConfig.conflictResolver, AcceptServer / '
        'AcceptClient / AcceptMerged / DeferResolution',
    place: CasePlace.experiment,
    at: '5',
    steps:
        'Switch live updates off (the sync panel) — on, they pull the other '
        'device\'s change at once, and the edit here meets no conflict. Then '
        'Lab, experiment 5: "Another device edits a todo", edit the same todo '
        'here and press Send now. The dialog asks.',
    log:
        'One page: the edit sent, the other device\'s version, your answer, '
        'and field by field who won — "you changed it here — your choice '
        'keeps it".',
    code: 'lib/features/sync/cubit/conflict_handler.dart',
  ),
  SyncCase(
    id: 'C2',
    family: CaseFamily.conflicts,
    title: 'autoPreserve: the notes merge by themselves',
    feature:
        'Both versions are merged field by field — the fields this device '
        'changed from here, every other field from the server — and the '
        'result is written onto the server based on the version it was '
        'merged with.',
    api: 'ConflictUtils.preservingMerge, MergeInfo, UpsertOp.changedFields',
    place: CasePlace.experiment,
    at: '5',
    steps:
        'Switch live updates off (the sync panel), then Lab, experiment 5: '
        '"Another device edits a note" (its body), change the note\'s title '
        'here and press Send now.',
    log:
        'title: yours — you changed it here; body: server — changed by the '
        'other device, not here.',
    code: 'lib/features/sync/data/notes_conflict_policy.dart',
  ),
  SyncCase(
    id: 'C3',
    family: CaseFamily.conflicts,
    title: 'serverWins: the tags the server keeps',
    feature:
        'On a conflict the server\'s version replaces this device\'s edit, '
        'every field of it, and the queued edit is dropped.',
    api: "TableConflictConfig(strategy: ConflictStrategy.serverWins)",
    place: CasePlace.here,
    steps:
        'Cases, serverWins: Set up, Rename here, Another device renames it, '
        'Send now.',
    log:
        'name: server — "you changed it here, but serverWins keeps the '
        'server\'s"; the row here reads as the other device wrote it.',
    code: 'lib/features/cases/data/case_sync.dart',
  ),
  SyncCase(
    id: 'C4',
    family: CaseFamily.conflicts,
    title: "clientWins: this device's preferences",
    feature:
        'On a conflict this device\'s version is forced onto the server '
        '(X-Force-Update), every field of it — a change made elsewhere to '
        'another field is overwritten.',
    api:
        'ConflictStrategy.clientWins, forcePush, X-Idempotency-Key '
        '{opId}:force:{fingerprint}',
    place: CasePlace.here,
    steps:
        'Cases, clientWins: Set up, Edit here (a sheet), Another device '
        'changes them, Send now — in this order: the other way round, live '
        'updates pull the other device\'s change before the edit, and nothing '
        'conflicts.',
    log:
        'Every field: yours; the other device\'s change to theme and '
        'notifications "is overwritten — the price of this strategy"; the '
        'forced push and its key.',
    code: 'lib/features/cases/data/case_sync.dart',
  ),
  SyncCase(
    id: 'C5',
    family: CaseFamily.conflicts,
    title: 'lastWriteWins: a reading position, and the clocks',
    feature:
        'The later write wins, whole — later by the clocks: the edit\'s time '
        'on the device that made it against the server\'s time of its '
        'version. A device whose clock runs behind loses with a later edit; '
        'one whose clock runs ahead wins with an earlier one.',
    api:
        'ConflictStrategy.lastWriteWins, Conflict.localTimestamp / '
        'serverTimestamp — the edit is queued with localTimestamp: from the '
        'demo\'s clock; the engine\'s SyncConfig(clock:) plays no part; '
        'TableConflictConfig.timestampField compares a field instead',
    place: CasePlace.here,
    steps:
        'Cases, lastWriteWins: set this device\'s clock (2 h behind, on '
        'time, 2 h ahead), Read 10 pages here, Another device turns pages, '
        'Send now. The edit here is the earlier one: behind or on time it '
        'loses, 2 h ahead it wins.',
    log:
        'Both times side by side and the verdict: "The server\'s is later, '
        'so its version wins, whole" — or this device\'s, forced.',
    code: 'lib/features/cases/data/case_repository.dart',
  ),
  SyncCase(
    id: 'C6',
    family: CaseFamily.conflicts,
    title: 'merge: a tally both devices add to',
    feature:
        'The table\'s own merge function decides, field by field, and the '
        'result is written onto the server based on the version it was '
        'decided against. Each device counts in its own '
        'slot, the merge keeps every slot\'s higher count: no increment is '
        'lost.',
    api: 'ConflictStrategy.merge, TableConflictConfig.mergeFunction',
    place: CasePlace.here,
    steps: 'Cases, merge: Set up, +1 here, Another device +2, Send now.',
    log: 'counts: merged — "A 1" and "A 0 · LAB 2" became "A 1 · LAB 2".',
    code: 'lib/features/cases/data/case_sync.dart',
  ),
  SyncCase(
    id: 'C7',
    family: CaseFamily.conflicts,
    title: 'deleted here, changed elsewhere',
    feature:
        'A delete based on an old version meets an edit: the merging '
        'strategies keep the edit (an edit beats a delete), the dialog asks.',
    api: 'Conflict.isDelete, DeleteOp, AcceptServer / AcceptClient',
    place: CasePlace.experiment,
    at: '9',
    steps: 'Lab, experiment 9: "Edit elsewhere, delete here", then Send now.',
    log: 'deleted: here yes, server no — and who won the row.',
    code: 'lib/features/sync/cubit/conflict_handler.dart',
  ),
  SyncCase(
    id: 'C8',
    family: CaseFamily.conflicts,
    title: 'changed here, deleted elsewhere',
    feature:
        'An edit meets a tombstone: the server answers with the deleted '
        'record, and the strategy decides whether the row comes back.',
    api: 'Conflict.isServerDeleted, Conflict.serverDeletedAt',
    place: CasePlace.experiment,
    at: '6',
    steps:
        'Edit a todo with the connection off (experiment 1), press '
        '"Another device deletes a todo" (experiment 6), switch the '
        'connection on and press Send now.',
    log:
        '"meanwhile the Lab\'s other device had deleted this todo", and '
        'deleted: who won.',
    code: 'lib/features/sync_log/model/run_story.dart',
  ),
  SyncCase(
    id: 'C9',
    family: CaseFamily.conflicts,
    title: 'a decision left for later',
    feature:
        'A conflict nobody answers stays queued and asks again at the next '
        'sync — also after a restart.',
    api:
        'DeferResolution, SyncEngine.getUnresolvedConflicts / '
        'resumeConflicts, OutboxEntry.hasUnresolvedConflict',
    place: CasePlace.experiment,
    at: '5',
    steps:
        'Start C1, and sign out while the dialog asks: the conflict is '
        'deferred. Sign in again: the session asks it again at once, in a run '
        'named "Unanswered conflicts".',
    log: '"Conflict — left for later": nobody decided.',
    code: 'lib/features/sync/cubit/conflict_handler.dart',
  ),
  // --- The outbox
  SyncCase(
    id: 'W1',
    family: CaseFamily.outbox,
    title: 'a write and its operation in one transaction',
    feature:
        'A local write and the operation that sends it are stored together, '
        'or neither is.',
    api:
        'SyncWriter.forTable → insertAndEnqueue, writeAndEnqueueOp (an edit, '
        'through the demo\'s EditWriter), writeAndEnqueueDelete',
    place: CasePlace.experiment,
    at: '1',
    steps:
        'Switch the connection off (experiment 1) and add a todo: its chip '
        'says "Only on this device". Switch it on, press Send now.',
    log: '"Created on the server", with every field it was created with.',
    code: 'lib/features/todos/data/todo_repository.dart',
  ),
  SyncCase(
    id: 'W2',
    family: CaseFamily.outbox,
    title: 'edits coalesce into one operation',
    feature:
        'Edits of one row that no push has taken yet fold into its queued '
        'operation: three edits before a sync are one request.',
    api:
        'SyncWriter(coalesce: true), enqueueCoalescing, '
        'watchPendingPushCount',
    place: CasePlace.experiment,
    at: '7',
    steps: 'Lab, experiment 7: "Edit twice, then send".',
    log:
        'One page, "Sent and accepted", the edit of every field the edits '
        'changed — one request.',
    code: 'lib/features/sync/data/edit_writer.dart',
  ),
  SyncCase(
    id: 'W3',
    family: CaseFamily.outbox,
    title: 'the fields a change names',
    feature:
        'Every operation says which fields it changed: what a merge is '
        'decided by, and what a queued edit keeps when it is re-based onto '
        'a newer version.',
    api: 'UpsertOp.changedFields, ChangedFieldsTracker, rebaseQueuedOutboxOps',
    place: CasePlace.experiment,
    at: '5',
    steps: 'Run C2: only the title is this device\'s change.',
    log: '"This device changed title and sent that edit" — the fields sent.',
    code: 'lib/features/notes/data/note_repository.dart',
  ),
  SyncCase(
    id: 'W4',
    family: CaseFamily.outbox,
    title: 'send right after every change',
    feature:
        'Every write starts a short timer; a burst of writes is one push '
        'of that kind.',
    api:
        'SyncConfig.pushOnEnqueue, enqueuePushDebounce, '
        'SyncEngine.setPushOnEnqueue, SyncTrigger.enqueue',
    place: CasePlace.syncPanel,
    steps:
        'Sync panel: switch on "Send right after every change", then tick a '
        'todo.',
    log: 'A run named "Sent after a change".',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'W5',
    family: CaseFamily.outbox,
    title: 'automatic sync',
    feature: 'A timer runs a sync every interval while the app is open.',
    api:
        'SyncTrigger.auto — the timer is the demo\'s sync service\'s '
        '(SyncService.setAutoSync); the engine\'s own, SyncEngine.startAuto, '
        'is not used',
    place: CasePlace.syncPanel,
    steps: 'Sync panel: switch on automatic sync, pick an interval.',
    log: 'Runs named "Automatic sync".',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'W6',
    family: CaseFamily.outbox,
    title: 'a failed send is retried by itself',
    feature:
        'With push-on-change on, a send that failed for want of a '
        'connection is tried again, backing off.',
    api:
        'SyncTrigger.retry, SyncConfig.backoffMin / backoffMax, '
        'OutboxEntry.nextAttemptAt',
    place: CasePlace.experiment,
    at: '1',
    steps:
        'Switch on "Send right after every change", switch the connection '
        'off (experiment 1), tick a todo; switch the connection on.',
    log: 'Runs named "Retry after a failure", until one gets through.',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'W7',
    family: CaseFamily.outbox,
    title: 'a change the server keeps refusing gets stuck',
    feature:
        'An operation refused for its own fault uses up its retry budget and '
        'is not sent any more, until it is retried or discarded.',
    api:
        'SyncConfig.maxOutboxTryCount, getStuckOperations, '
        'retryStuckOperations, dropStuckOperations',
    place: CasePlace.experiment,
    at: '4',
    steps:
        'Lab, experiment 4: poison the first todo, edit it, press Send now '
        'five times; then Retry or Discard from its chip.',
    log: '"attempt 3 of 5", then "Stuck: out of attempts".',
    code: 'lib/features/sync/views/item_sync_sheet_view.dart',
  ),
  SyncCase(
    id: 'W8',
    family: CaseFamily.outbox,
    title: 'a forced push has a key of its own',
    feature:
        'A resolution forced onto the server carries its own idempotency '
        'key, so a server that replays answers by key cannot replay the '
        '409.',
    api: 'X-Force-Update, X-Force-Delete, X-Idempotency-Key',
    place: CasePlace.here,
    steps: 'Run C4.',
    log: '"forced onto the server (X-Force-Update, key …:force:…)".',
    code: 'lib/features/sync_log/data/sync_wire.dart',
  ),
  SyncCase(
    id: 'W9',
    family: CaseFamily.outbox,
    title: 'giving up on edits never sent',
    feature:
        'The edits that waited unsent too long are dropped from the outbox: '
        'the rows keep them, the server never gets them.',
    api: 'OutboxService.purgeOlderThan(threshold, kinds: {labels})',
    place: CasePlace.tables,
    at: 'labels',
    steps:
        'Tables, Writing: an edit that waited a minute, then Give up on edits '
        'older than a minute… — the dialog names each; scenario W9.',
    log:
        'Nothing is sent; the row\'s chip says "Given up here" and Ask the '
        'server shows the older value it keeps — until the server\'s next '
        'version arrives.',
    code: 'lib/features/tables/data/feature_repository.dart',
  ),
  // --- Pulling
  SyncCase(
    id: 'P1',
    family: CaseFamily.pulling,
    title: 'many rows arrive page by page',
    feature:
        'A pull asks for a page at a time; every stored page moves the '
        'cursor (updatedSince + afterId), so ties of a timestamp are never '
        'skipped.',
    api:
        'SyncConfig.pageSize, PullPage.nextPageToken, cursors, '
        'PullPageProcessedEvent',
    place: CasePlace.here,
    steps:
        'Cases, many pages: "Another device adds 1,200 tags", Get changes. '
        'With live updates on, their wake is that pull: a "Live update" run '
        'shows the pages, and Get changes brings nothing more.',
    log:
        '"Pulled page by page — tags: 50 × 24 · 3": the demo asks for 50 '
        "rows a page (the engine's default is 500).",
    code: 'lib/features/cases/views/cases_lab_view.dart',
  ),
  SyncCase(
    id: 'P2',
    family: CaseFamily.pulling,
    title: 'an interrupted pull goes on where it stopped',
    feature:
        'A pull cut off after a page has stored that page and moved its '
        'cursor; the next one asks for what follows.',
    api: 'cursors, fullResyncRun (resumable)',
    place: CasePlace.here,
    steps:
        'Cases, many pages: arm "Cut after one page", add the rows, '
        'Get changes twice.',
    log:
        'The first run fails after one page ("Stored before it failed — '
        'tags: 50"); the second pulls the rest from its cursor.',
    code: 'lib/features/cases/views/cases_lab_view.dart',
  ),
  SyncCase(
    id: 'P3',
    family: CaseFamily.pulling,
    title: 'a delete elsewhere arrives as a tombstone',
    feature:
        'A pull brings deleted rows with their deleted_at, so a delete '
        'reaches every device.',
    api: 'includeDeleted, deleted_at',
    place: CasePlace.experiment,
    at: '6',
    steps:
        'Lab, experiment 6, then Get changes — a "Live update" run with live '
        'updates on.',
    log: '"Deleted by the Lab\'s other device".',
    code: 'lib/features/todos/data/todo_repository.dart',
  ),
  SyncCase(
    id: 'P4',
    family: CaseFamily.pulling,
    title: 'a row the app cannot read is skipped',
    feature:
        'One unreadable row does not stop its kind: it is reported and '
        'skipped, the page is stored, the cursor moves on.',
    api:
        'SyncConfig.skipInvalidPulledRows, ParseException (a row the database '
        'refuses: DatabaseException), PullStats.errors',
    place: CasePlace.syncScenarios,
    at: 'K1-13',
    steps: 'Sync scenarios, K1-13.',
    log:
        'Nothing: K1-13 runs an engine of its own on a scratch database and '
        'prints what it counted. A pull of the session\'s own that meets such '
        'a row gets a "Skipped" page with the reason.',
    code: 'lib/features/lab/data/scenarios/sync_scenarios.dart',
  ),
  SyncCase(
    id: 'P5',
    family: CaseFamily.pulling,
    title: 'a full resync',
    feature:
        'Every row read again, from the start of each kind: asked for, or '
        'due (the first sync of a database, then every seven days); '
        'resumable.',
    api:
        'SyncEngine.fullResync / fullResyncRun, fullResyncInterval, '
        'FullResyncStarted(reason)',
    place: CasePlace.syncPanel,
    steps:
        'Sync panel: Full resync. Or put the engine\'s clock a week ahead (Lab, '
        'experiment 17) and press Sync now: a full resync is due.',
    log:
        '"Full resync", or "Sync · full resync" when it was due — a new '
        'user\'s first: "Live updates connected · full resync".',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'P6',
    family: CaseFamily.pulling,
    title: 'a pull over a change still queued here',
    feature:
        'A row with a change queued here keeps this device\'s version: the '
        'pull does not store the server\'s version over it, and the queued '
        'change meets that version as a conflict at the next push.',
    api:
        'the pull (CacheUpdateEvent.waiting, '
        'SyncDatabaseMixin.queuedEntityIds), the outbox',
    place: CasePlace.experiment,
    at: '5',
    steps:
        'Edit a todo with the connection off, press "Another device edits a '
        'todo", switch on, press Get changes — not Send now.',
    log: '"This device still had a change of it queued…".',
    code: 'lib/features/sync_log/data/sync_wire.dart',
  ),
  // --- Relations
  SyncCase(
    id: 'R1',
    family: CaseFamily.relations,
    title: 'a pulled update keeps the children',
    feature:
        'A row pulled over the one that is there is an upsert of it, never '
        'a delete and an insert: with foreign keys on, the delete would take '
        'the row\'s children along.',
    api:
        'the pull\'s insertAllOnConflictUpdate; PRAGMA foreign_keys; '
        'REFERENCES … ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED',
    place: CasePlace.tables,
    at: 'checklists',
    steps:
        'Tables, Relations: Add a checklist, Send now, Rename elsewhere, Get '
        'changes (a "Live update" run with live updates on) — the three items '
        'stay. Scenario R1 measures the rowid, and what INSERT OR REPLACE '
        'would have done.',
    log:
        'A Get changes run: the checklist received, "changed by the Lab\'s '
        'other device"; nothing of its items.',
    code: 'lib/database/tables/features.dart',
  ),
  SyncCase(
    id: 'R2',
    family: CaseFamily.relations,
    title: 'a key of two columns',
    feature:
        'A table keyed on two columns — checklist_items on (checklist_id, '
        'position) — carries the id the server keys it on in its id column, '
        'and the engine finds a row by that column.',
    api: 'SyncableTable.entityIdColumn',
    place: CasePlace.tables,
    at: 'checklists',
    steps:
        'Tables, Relations: tick an item here, tick another elsewhere, Send '
        'now and Get changes; scenario R2.',
    log: 'The item\'s page names it checklist_items/<checklist>:<position>.',
    code: 'lib/features/tables/data/feature_sync.dart',
  ),
  SyncCase(
    id: 'R3',
    family: CaseFamily.relations,
    title: 'a delete that takes the children along',
    feature:
        'Deleting a checklist tombstones its items on the server; one pull '
        'brings every tombstone, and a restore writes them back over their '
        'tombstones.',
    api:
        'tombstones (deleted_at, includeDeleted); the backend\'s cascade '
        '(tombstoneChecklistItems)',
    place: CasePlace.tables,
    at: 'checklists',
    steps:
        'Tables, Relations: Delete elsewhere, Get changes (a "Live update" run '
        'with live updates on) — the checklist and its items are tombstones; '
        'Restore, Send now; scenario R3.',
    log:
        'A pull with deletions: "Deleted by the Lab\'s other device", the '
        'checklist and each item.',
    code: 'example/backend/lib/api/features_api.dart',
  ),
  SyncCase(
    id: 'R4',
    family: CaseFamily.relations,
    title: 'a first pull after many deletions',
    feature:
        'A device that pulls a kind for the first time stores the live rows '
        'alone: a tombstone of a row it never had deletes nothing here, so it '
        'is neither stored nor counted as a deletion.',
    api:
        'tombstones (deleted_at, includeDeleted), '
        'CacheUpdateEvent.unknownDeletes; the lists\' deleted_at filter',
    place: CasePlace.tables,
    at: 'checklists',
    steps:
        'Tables, the page\'s scenarios: R4 — another device writes 100 '
        'checklists and deletes 90; a device of its own pulls them for the '
        'first time.',
    log:
        '"R4 PASS — … received 100 rows: 10 live, 0 tombstone(s) of rows it '
        'never had stored; a list shows 10."',
    code:
        'example/docs_example/lib/features/lab/data/scenarios/'
        'table_scenarios.dart',
  ),
  SyncCase(
    id: 'R5',
    family: CaseFamily.relations,
    title: 'a tombstone the server purged',
    feature:
        'A delete whose tombstone the server forgot before this device '
        'pulled never arrives: the row stays here, live, until a full resync '
        'that clears the tables.',
    api:
        'SyncService.fullResync(clearData: true); the backend\'s '
        '/simulate/purge_tombstones',
    place: CasePlace.tables,
    at: 'checklists',
    steps:
        'Switch live updates off (the sync panel) — on, the delete wakes this '
        'device and its pull brings the tombstones before the server forgets '
        'them. Then Tables, Relations: Delete elsewhere, The server forgets '
        'its tombstones, Get changes — the checklist stays; Full resync, '
        'every table cleared first — it goes. Scenario R5.',
    log:
        'The Get changes run receives nothing; the full resync\'s run reads '
        'every kind again.',
    code: 'example/backend/lib/services/simulation_service.dart',
  ),
  // --- Transport
  SyncCase(
    id: 'T1',
    family: CaseFamily.transport,
    title: 'batch push',
    feature:
        'The queued operations go out as POST /batch requests; the server '
        'answers each operation on its own, so a refused one is refused '
        'alone.',
    api: 'RestTransport(enableBatch: true, batchSize:), POST /batch',
    place: CasePlace.tables,
    at: 'readings',
    steps:
        'Tables, Transport: Add 20, two out of range; Send the readings — one '
        'request; the two refused rows say so. Scenario T1.',
    log:
        'The readings have an engine of their own (a transport is per '
        'engine): the section\'s "The last send" counts the requests.',
    code: 'lib/features/tables/data/readings_sync.dart',
  ),
  SyncCase(
    id: 'T2',
    family: CaseFamily.transport,
    title: 'push concurrency',
    feature:
        'Batch requests — or single ones — go out a few at a time: never more '
        'than pushConcurrency in flight.',
    api: 'RestTransport(pushConcurrency:)',
    place: CasePlace.tables,
    at: 'readings',
    steps: 'Tables, Transport: scenario T2 — sixty readings, batches of ten.',
    log: '"at most 2 at a time" in the last send.',
    code: 'lib/features/tables/data/readings_sync.dart',
  ),
  SyncCase(
    id: 'T3',
    family: CaseFamily.transport,
    title: 'Retry-After',
    feature:
        'A 429 or a 5xx that says how long to wait is sent again after that '
        'long — at least backoffMin — not after the transport\'s own backoff. '
        'A wait longer than backoffMax fails the request at once, carrying it '
        '(TransportException.retryAfter), and the engine\'s retry comes back '
        'no sooner.',
    api:
        'RestTransport (Retry-After in seconds or as an HTTP date), '
        '/simulate/throttle',
    place: CasePlace.tables,
    at: 'readings',
    steps:
        'Tables, Transport: Answer the next send 429, Send the readings — '
        'their chips say "Retrying at …"; scenario T3.',
    log: '"1 answered 429, waited 2.00 s" in the last send.',
    code: 'lib/features/tables/data/readings_sync.dart',
  ),
  // --- Live updates
  SyncCase(
    id: 'L1',
    family: CaseFamily.live,
    title: 'a change on another device arrives in a second',
    feature: 'The backend says which kind changed; the app pulls that kind.',
    api: 'SocketWakeListener.channel, WebSocketWakeChannel, SyncTrigger.wake',
    place: CasePlace.syncPanel,
    steps:
        'Open another device beside this one ("New device" in the window\'s '
        'title bar, or the demo in a second tab with ?device=B), sign in '
        'there as the same user, and change a todo there.',
    log: 'A run named "Live update".',
    code: 'lib/features/sync/cubit/live_updates.dart',
  ),
  SyncCase(
    id: 'L2',
    family: CaseFamily.live,
    title: 'a burst of changes is one pull',
    feature:
        'Wakes are collected for a moment, then one pull runs per kind; '
        'wakes during it cause exactly one more.',
    api:
        'SocketWakeListener.channel(debounce:), onWakeEvent — once per kind '
        'and burst, with the WakeEvent of its wakes',
    place: CasePlace.here,
    steps:
        'With live updates on, Cases, a burst: "Another device makes 5 '
        'changes".',
    log: 'One or two "Live update" runs for the five rows, not five.',
    code: 'lib/features/sync/cubit/live_updates.dart',
  ),
  SyncCase(
    id: 'L3',
    family: CaseFamily.live,
    title: 'a reconnect catches up',
    feature: 'After every (re)connect one pull of every kind catches up.',
    api: 'the wake listener\'s catchUp',
    place: CasePlace.experiment,
    at: '1',
    steps: 'Switch the connection off and on again (experiment 1).',
    log:
        'A run named "Live updates connected" — what may have changed while '
        'they were not listening is pulled, perhaps nothing — of every kind.',
    code: 'lib/features/sync/cubit/live_updates.dart',
  ),
  SyncCase(
    id: 'L4',
    family: CaseFamily.live,
    title: 'back on screen, the app catches up',
    feature:
        'Hidden, the automatic sync waits; back on screen, one sync catches '
        'up on what changed meanwhile. A glance away — the window unfocused '
        '(inactive) — costs nothing.',
    api:
        'AppLifecycleSyncHandler(onPause:, onResume:), WidgetsBindingObserver, '
        'SyncTrigger.auto',
    place: CasePlace.here,
    steps:
        'Cases, back on screen: Take the app away and back — or switch to '
        'another browser tab and back.',
    log:
        'A run named "Back on screen", with the tag the other device added '
        'while the app was away received.',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'L5',
    family: CaseFamily.live,
    title: 'the network is back, the app catches up',
    feature:
        'When the network returns after a loss, one sync catches up; a '
        'change of network with no loss before it — Wi-Fi to mobile data — '
        'costs nothing.',
    api:
        'NetworkSyncHandler(connectivity:, onReconnect:), connectivity_plus, '
        'ConnectivityPlatform',
    place: CasePlace.here,
    steps:
        'Cases, the network is back: Drop the network and bring it back — or '
        'turn the Wi-Fi off and on, or DevTools → Network → Offline.',
    log:
        'A run named "The network is back", with the tag the other device '
        'added meanwhile received.',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'L6',
    family: CaseFamily.live,
    title: 'the readings, woken over socket.io',
    feature:
        'The backend says every change on two feeds: /ws, and the same in '
        'socket.io\'s shape. The readings are woken over socket.io, and an '
        'engine of their own pulls them.',
    api: 'SocketWakeListener.channel, SocketIoWakeChannel (sync:wake)',
    place: CasePlace.here,
    steps:
        'Cases, the readings over socket.io: Another device writes a reading '
        '— /ws is off for the moment.',
    log:
        'A run named "Live update (socket.io)", with the reading the other '
        'device wrote received.',
    code: 'lib/features/sync/cubit/socket_io_updates.dart',
  ),
  // --- Failures
  SyncCase(
    id: 'F1',
    family: CaseFamily.failures,
    title: 'no connection',
    feature:
        'A failure that is not the change\'s fault costs no attempt: it '
        'waits, however long.',
    api: 'SyncErrorInfo.isEnvironmental, NetworkException',
    place: CasePlace.experiment,
    at: '1',
    steps: 'Lab, experiment 1.',
    log: '"Not sent: waiting … costs no attempt".',
    code: 'lib/features/sync/data/switchable_client.dart',
  ),
  SyncCase(
    id: 'F2',
    family: CaseFamily.failures,
    title: 'an expired sign-in',
    feature:
        'A 401 is renewed once in the request and never counted against '
        'the change.',
    api:
        'RestTransport(refreshToken:) — the demo\'s is '
        'UserCredentials.renewedAuthorization, which signs in again',
    place: CasePlace.experiment,
    at: '2',
    steps: 'Lab, experiment 2.',
    log: 'The attempt\'s HTTP 401 and that it costs nothing.',
    code: 'lib/features/session/data/user_credentials.dart',
  ),
  SyncCase(
    id: 'F3',
    family: CaseFamily.failures,
    title: 'a server that is down, or slow',
    feature:
        'A 5xx is retried with backoff; a request past its timeout is '
        'aborted and retried.',
    api: 'RestTransport(maxRetries, backoffMin/Max, requestTimeout)',
    place: CasePlace.experiment,
    at: '3',
    steps: 'Lab, experiments 3 and 8.',
    log: '"It took 2 requests: … first, then a retry got through".',
    code: 'lib/features/sync/cubit/sync_service.dart',
  ),
  SyncCase(
    id: 'F4',
    family: CaseFamily.failures,
    title: 'what a server can answer',
    feature:
        'A 409 without the record is an error, a 404 edit stays queued, an '
        'id is one URL segment.',
    api: 'PushConflict, PushNotFound, TransportException',
    place: CasePlace.syncScenarios,
    at: 'K1-8',
    steps: 'Sync scenarios: K1-8, K2-48, K1-4.',
    log: 'Scenario evidence.',
    code: 'lib/features/lab/data/scenarios/sync_scenarios.dart',
  ),
  // --- Users
  SyncCase(
    id: 'U1',
    family: CaseFamily.users,
    title: 'a database per user on each device',
    feature:
        'Every user has a database of their own; a switch costs no pull, '
        'and one user\'s queued changes wait for them. The database is '
        'claimed for the user it is first opened for, and refused to anybody '
        'else.',
    api:
        'one SyncEngine per user database; claimSyncOwner, '
        'createRestSyncEngine(owner:), DatabaseOwnerException',
    place: CasePlace.usersLab,
    steps: 'Users lab, U1–U12, SD-2 and SD-3.',
    log: 'Each user\'s log is their own.',
    code: 'lib/features/session/data/session.dart',
  ),
  // --- Search
  SyncCase(
    id: 'S1',
    family: CaseFamily.search,
    title: 'every write indexed, whoever made it',
    feature:
        'SQLite triggers queue every write — a pull, a resolution, this '
        'device — and the engine indexes it.',
    api: 'Searchable, SearchableTable.of, SearchEngine.results',
    place: CasePlace.searchTab,
    steps: 'Search for a todo another device changed.',
    log: '—',
    code: 'lib/features/search/data/app_search.dart',
  ),
  SyncCase(
    id: 'S2',
    family: CaseFamily.search,
    title: 'text that is not in the row',
    feature:
        'A content callback downloads a note\'s attachment; failures are '
        'retried, the document is never withheld.',
    api:
        'SearchableTable.of(content:), SearchConfig.isTransient (the demo\'s '
        'isTransientAttachmentFailure), contentTimeout',
    place: CasePlace.searchLab,
    steps: 'Search lab: the attachments card; scenario S3.',
    log: '—',
    code: 'lib/features/search/data/attachment_text.dart',
  ),
  SyncCase(
    id: 'S3',
    family: CaseFamily.search,
    title: 'rebuild, verify, stuck documents',
    feature:
        'A rebuild is built beside the live index and swapped in; verify '
        'finds damage; documents that keep failing are stuck.',
    api: 'SearchEngine.rebuild / verify / optimize, getStuckDocuments',
    place: CasePlace.searchLab,
    steps: 'Search lab: Rebuild, Verify; the stuck card.',
    log: '—',
    code: 'lib/features/lab/cubit/search_lab_runner.dart',
  ),
  SyncCase(
    id: 'S4',
    family: CaseFamily.search,
    title: 'scopes, #tags and foldings',
    feature:
        'A search narrowed to channels by chips or #tags; "sehir" finds '
        '"şehir", "igdir" finds "Iğdır".',
    api: 'scopesOf, parseScopeTags, SearchConfig.foldings / queryVariants',
    place: CasePlace.searchTab,
    steps: 'Search tab: #destek sunucu; sehir.',
    log: '—',
    code: 'lib/features/search/cubit/search_cubit.dart',
  ),
  // --- Not here yet
  SyncCase(
    id: 'X1',
    family: CaseFamily.missing,
    title: 'what has no case yet',
    feature: '412 / 428.',
    api: 'sendIfMatch',
    place: CasePlace.nowhere,
    steps: '—',
    log: '—',
    code: 'docs/cases.md',
  ),
];
