import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/edge_probes.dart';
import 'package:docs_example/features/lab/data/scenarios/edge_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/handler_scenarios.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_probes.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:uuid/uuid.dart';

const _kind = 'todos';
const _uuid = Uuid();

/// Behaviours the sync stack must guarantee, each checked against the real
/// engine — and, where a server is involved, the real demo backend.
final List<Scenario> syncScenarios = [
  const Scenario(
    id: 'K1-1',
    title: 'Deferred conflict does not spin the push loop',
    expectation:
        'When a conflict stays unresolved, sync() pushes the operation once, '
        'finishes, and leaves it in the outbox for the next sync.',
    run: _deferredConflictDoesNotSpin,
  ),
  const Scenario(
    id: 'K1-2',
    title: 'A field the user cleared stays cleared after a conflict',
    expectation:
        'Clearing the description offline while the server changes another '
        'field ends with description == null and the server change kept.',
    run: _explicitClearSurvivesConflict,
  ),
  const Scenario(
    id: 'K1-3',
    title: 'Merging lists of objects without ids does not duplicate them',
    expectation:
        'Merging two equal checklists of id-less objects keeps one copy of '
        'each item, no matter how many conflict rounds happen.',
    run: _idLessListsDoNotDuplicate,
  ),
  const Scenario(
    id: 'K1-4',
    title: 'Entity ids are encoded into the request URL',
    expectation:
        'An id such as "a#b" is sent as one encoded path segment, and the '
        'id ".." never produces a request against the collection root.',
    run: _idsAreEncodedIntoTheUrl,
  ),
  const Scenario(
    id: 'K1-6',
    title: 'A stalled server cannot hang the client forever',
    expectation:
        'With the server stalling for 6 s, a request bounded to 1 s fails '
        'after about 1 s instead of waiting for the server.',
    run: _stalledServerIsBounded,
  ),
  const Scenario(
    id: 'K1-7',
    title: 'Zone-less server timestamps do not shift the pull cursor',
    expectation:
        'A page whose last item has updated_at "2024-01-01T10:00:00.000" '
        'stores the cursor 2024-01-01T10:00:00Z in every time zone.',
    run: _zoneLessTimestampsKeepTheCursor,
  ),
  const Scenario(
    id: 'K1-7c',
    title: 'An empty page that names a next page is not the end of a pull',
    expectation:
        'When the server answers the first page with no items but a next '
        'page token, the pull follows the token and still stores the rows '
        'behind it.',
    run: _emptyPageWithNextTokenIsFollowed,
  ),
  const Scenario(
    id: 'K1-8',
    title: 'A 409 without the current record is an error, not a conflict',
    expectation:
        'A 409 whose body carries no record (a proxy or a default error '
        'handler) must not be "resolved" against made-up server data: no '
        'forced overwrite is sent, the operation stays queued and the next '
        'sync delivers it.',
    run: _bareConflictIsNotResolved,
  ),
  const Scenario(
    id: 'K1-10',
    title: 'Your own edits never conflict with yourself',
    expectation:
        'With nobody else writing, an edit after sync — and then two quick '
        'edits pushed by a single sync — are accepted without any conflict, '
        'although the app stamps updatedAt with "now" on every edit.',
    run: _ownEditsDoNotConflict,
  ),
  const Scenario(
    id: 'K1-11',
    title: 'Being offline or signed out never parks your queued writes',
    expectation:
        'A write queued while the server is unreachable for $_failedSyncs '
        'syncs, and then rejected with 401 for $_failedSyncs more, is not '
        'counted as a failed attempt of that write: it is never reported as '
        'stuck and is delivered by the first sync that gets through.',
    run: _outagesDoNotParkWrites,
  ),
  const Scenario(
    id: 'K2-43',
    title: 'A delete made on another device reaches this one',
    expectation:
        'After another client deletes a synced todo, the next pull marks the '
        'local row as deleted, so the app stops showing it.',
    run: _remoteDeleteArrives,
  ),
  const Scenario(
    id: 'D1',
    title: 'Two devices, one backend',
    expectation:
        'A todo and a note created on device A reach device B through the '
        'server; an edit made on B reaches A; and a delete made on A makes '
        'the row disappear from B.',
    run: _twoDevicesShareOneBackend,
  ),
  const Scenario(
    id: 'K1-13',
    title: 'One unreadable row cannot stop a kind from syncing',
    expectation:
        'When the server keeps sending a row the app cannot read among good '
        'ones, the good rows arrive, the bad one is reported, and the next '
        'sync moves on instead of failing at the same place again.',
    run: _poisonedRowIsSkipped,
  ),
  const Scenario(
    id: 'K1-14',
    title: 'An interrupted full resync continues instead of starting over',
    expectation:
        'When a full resync is cut off after its first page, the next sync '
        'asks for what follows that page — not for everything again — and '
        'a push-only sync never sets off a full resync.',
    run: _interruptedResyncResumes,
  ),
  const Scenario(
    id: 'K2-48',
    title: 'An edit the server answers with 404 is not dropped silently',
    expectation:
        'A rejected edit stays queued and is reported as an error; it used '
        'to be acknowledged like a success and vanished without a trace.',
    run: _notFoundUpsertIsNotDropped,
  ),
  const Scenario(
    id: 'K2-49',
    title: 'Discarding a stuck change puts the server version back',
    expectation:
        'After a change the server keeps rejecting is discarded, the item '
        'shows what the server has — not the edit that was given up while '
        'nothing marks it as unsent any more.',
    run: _discardRestoresTheRow,
  ),
  const Scenario(
    id: 'K1-15',
    title: 'One conflict that cannot be resolved does not block the kind',
    expectation:
        'When the server reports a conflict with a record the app cannot '
        'read, the conflict next to it is still resolved and acknowledged, '
        'the sync does not fail, and the pull still runs.',
    run: _unreadableConflictDoesNotBlockTheKind,
  ),
  const Scenario(
    id: 'K2-50',
    title: 'A full resync does not resend what a push is already sending',
    expectation:
        'While the push of a new item is still on its way, a full resync '
        'waits for it: the item is sent once, not twice at the same time.',
    run: _fullResyncWaitsForThePush,
  ),
  const Scenario(
    id: 'R1',
    title: 'What the UI watches follows a sync without a restart',
    expectation:
        'A subscription to the pending count that was opened before a write '
        'reports 1 after the write and 0 after the sync that delivered it — '
        'the same subscription, no reload. Item labels and the "waiting" '
        'badge are built on exactly this.',
    run: _streamsFollowASync,
  ),
  const Scenario(
    id: 'P1',
    title: 'Outbox queries use indexes, also on a database from before them',
    expectation:
        'On a database created without the outbox indexes, the first sync '
        'adds them; with $probeQueuedOps operations queued, taking a batch '
        '— also the first operation of each row, as a push takes it — and '
        're-basing an entity read the queue through an index instead of '
        'scanning and sorting it.',
    run: outboxQueriesAreIndexed,
  ),
  const Scenario(
    id: 'P3',
    title: 'A pushed batch is written back in one transaction',
    expectation:
        'After pushing $probeBatchOps operations in one batch, the server '
        'rows, the acknowledgement and the re-base are committed together: '
        'two commits for the batch — the one that marks it as being sent, and '
        'the one that writes the result back — instead of one per statement.',
    run: batchIsCommittedOnce,
  ),
  // The probes: invariants of the sync stack, each measured and printed
  // with every number (sync_probes.dart).
  const Scenario(
    id: 'P4',
    title: 'A page of a pull is one transaction',
    expectation:
        '$probePullRows rows on the server, pulled $probePullPageSize at a '
        'time: $probePullPages list requests; each page is one transaction '
        'that writes its rows and the cursor together, nothing is written '
        'outside a transaction, and a watch of the table hears of each page '
        'once — not of every row.',
    run: pullPageIsOneTransaction,
  ),
  const Scenario(
    id: 'P5',
    title: 'Edits of one row fold into one request',
    expectation:
        '$probeEdits edits of one row before a push are one operation '
        'carrying the last edit, sent as one PUT; a writer made with '
        'coalesce: false queues $probeEdits operations and sends $probeEdits '
        'PUTs — one per batch, each based on the one before — and neither '
        'conflicts.',
    run: editsOfOneRowCoalesce,
  ),
  const Scenario(
    id: 'P6',
    title: 'Writes push themselves after the debounce',
    expectation:
        'With pushOnEnqueue, 5 writes within the debounce '
        '($probeDebounceMs ms) are one run the engine starts itself '
        '(trigger: enqueue), no sooner than the debounce, with one push '
        "batch of 5; a write made inside the caller's own transaction is "
        'pushed the same way.',
    run: writesPushThemselves,
  ),
  const Scenario(
    id: 'P7',
    title: 'An edit made while its row is being pushed is kept',
    expectation:
        'While a slow server holds the PUT of a row, an edit of that row is '
        'an operation of its own — not folded into the one on its way — the '
        'next batch sends it (2 PUTs in all), and the row shows it all '
        'along: the write-back of the first batch does not put the older '
        'version over it.',
    run: editDuringPushIsKept,
  ),
  const Scenario(
    id: 'P8',
    title: 'Retries keep to their schedule',
    expectation:
        'An operation the server refuses (422) costs one attempt per sync — '
        'tryCount 1 to 5 — and is left alone after maxOutboxTryCount: stuck, '
        'no more requests. One it cannot deliver (503) is retried by the '
        'engine itself on the backoff (200, 400, 800 ms), never sooner and '
        'at no cost. lastTriedAt and nextAttemptAt are on SyncConfig.clock.',
    run: retriesFollowTheSchedule,
  ),
  const Scenario(
    id: 'P9',
    title: 'An expired token is renewed once',
    expectation:
        'A push with an expired token costs one renewal and one more request '
        '(401, then every operation goes through with the new token) and no '
        'attempt of any operation; when the renewal fails, the sync fails '
        'with a SyncException (auth) and the queue stays as it was, '
        'tryCount 0.',
    run: expiredTokenIsRenewedOnce,
  ),
  const Scenario(
    id: 'P10',
    title: "412 and 428 are conflicts, settled by the table's strategy",
    expectation:
        'A server that checks versions with HTTP preconditions answers a '
        'stale write 412 (If-Match sent) or 428 (none): each is one '
        "conflict, resolved by the table's strategy (clientWins, over a "
        'global serverWins) with one PUT and one forced PUT — no error, no '
        'loop (guard: 30 requests).',
    run: preconditionFailuresAreConflicts,
  ),
  const Scenario(
    id: 'P11',
    title: 'A full resync pages once and commits page by page',
    expectation:
        '$probeResyncRows rows in pages of $probeResyncPageSize: '
        '$probeResyncPages list requests and every row stored once; each '
        "page is one transaction with its rows and the kind's cursor (so an "
        'interrupted resync resumes), nothing is written outside a '
        'transaction, and the last-full-resync time is written once, at the '
        'end. One FullResyncStarted, one run started and completed.',
    run: fullResyncPagesOnce,
  ),
  const Scenario(
    id: 'P12',
    title: 'Deletes travel both ways',
    expectation:
        'A delete made here is one DELETE, and the app shows the row neither '
        'before the push nor after the sync; a delete made on another device '
        'arrives as a tombstone that takes the row away inside the '
        'transaction of its page.',
    run: deletesTravelBothWays,
  ),
  const Scenario(
    id: 'P13',
    title: 'A sync writes only inside transactions',
    expectation:
        'One whole sync() — pushing 3 operations, pulling what another '
        'device wrote, moving the cursor — makes no write outside a '
        'transaction.',
    run: syncWritesOnlyInTransactions,
  ),
  const Scenario(
    id: 'P14',
    title: 'Every run is announced and completed once',
    expectation:
        'A sync() of two kinds is two runs, each started once and completed '
        'once under its own runId; a full resync is one run with one '
        'FullResyncStarted; the PushBatchProcessedEvents match the push '
        'calls, and the conflict events the conflicts counted.',
    run: everyRunIsReportedOnce,
  ),
  const Scenario(
    id: 'P15',
    title: 'Watches hear of a push once per commit',
    expectation:
        'During a push of $probeBatchOps operations, a watch of the todos '
        'table and watchOutboxEntries each emit at most once per commit of '
        'the push (2) — not once per row.',
    run: watchersFireOncePerCommit,
  ),
  const Scenario(
    id: 'P16',
    title: 'A sync() during a sync() joins it',
    expectation:
        'A second sync() called while one is running joins it: one run, the '
        'requests of one run (the same work alone costs as many), and the '
        "second call gets the first call's stats.",
    run: secondSyncJoinsTheFirst,
  ),
  const Scenario(
    id: 'P17',
    title: 'A push stays within its statement budget',
    expectation:
        'A push of $probeBatchOps operations runs at most $probeBatchOps + '
        '$probeStatementSlack statements: one per operation and a fixed few '
        '— no query per operation (N+1).',
    run: pushStaysWithinItsStatementBudget,
  ),
  const Scenario(
    id: 'P18',
    title: 'Search: one transaction per batch, the FTS index, fast',
    expectation:
        'A batch of $probeIndexedDocs documents is written in one '
        'transaction; the search statement is answered through the FTS index '
        '(EXPLAIN QUERY PLAN), not a scan; and a search over '
        '$probeSearchRows rows takes less than $probeSearchBudgetMs ms.',
    run: searchIndexAndQueryPlan,
  ),
  const Scenario(
    id: 'P19',
    title: 'Rows written in the same millisecond all arrive',
    expectation:
        '${probeTieBursts * probeTieBurst} rows another device writes '
        '$probeTieBurst at a time — many share a version — pulled '
        '$probeTiePageSize at a time: every one arrives. The client sends '
        "each page's position as updatedSince and afterId; a server that "
        'pages by updatedSince alone skips the rows tied with the last of a '
        'page.',
    run: tiedRowsAllArrive,
  ),
  const Scenario(
    id: 'P20',
    title: 'Discarding a stuck edit hands the row to the edit behind it',
    expectation:
        'A title edit the server refuses (422) until it is stuck, then a '
        'priority edit of the same todo; Discard stuck: the priority edit '
        "goes out as a plain PUT on the server's version — 200, no conflict "
        'with this device itself — without the discarded title, which the row '
        'loses too.',
    run: discardHandsTheRowOver,
  ),
  const Scenario(
    id: 'P21',
    title: 'An edit behind a failed send is based on the server',
    expectation:
        'A send fails (503); the edit made after it is an operation of its '
        "own, based on the server's version — the failed one's base — not on "
        "this device's own write time; once the server is back both go out, "
        'two PUTs, no conflict.',
    run: editBehindAFailedSendIsBasedOnTheServer,
  ),
  const Scenario(
    id: 'P22',
    title: "A new device does not store others' old deletions",
    expectation:
        '$probeNewDeviceRows todos written on another device, '
        '$probeNewDeviceDeleted of them deleted there; a new device\'s first '
        'pull receives all $probeNewDeviceRows, stores the '
        '${probeNewDeviceRows - probeNewDeviceDeleted} that are there, and '
        'neither stores nor counts as deletions the tombstones of rows it '
        'never had.',
    run: newDeviceSkipsForeignTombstones,
  ),
  const Scenario(
    id: 'P23',
    title: 'A failed run is named by its error',
    expectation:
        'A pull answered 503 fails its run: the run ends with a '
        'SyncErrorEvent carrying the runId of its SyncRunStarted and its '
        'kind, and no SyncCompleted — a log can close the run it opened.',
    run: failedRunIsNamed,
  ),
  const Scenario(
    id: 'P24',
    title: 'The events carry what a log shows',
    expectation:
        'With eventsCarryRows, a pushed todo\'s event carries its row and '
        "the server's answer, a pulled page's event its rows; a conflict the "
        'merge strategy settles is announced by a DataMergedEvent naming the '
        'title as this device\'s and the priority as the server\'s.',
    run: eventsCarryWhatALogShows,
  ),
  const Scenario(
    id: 'P25',
    title: 'The outbox an app watches is read through its indexes',
    expectation:
        'With $probeQueuedOps operations queued, one row\'s entries (an '
        "item's sync badge) are found through (kind, entity_id) — not by "
        'walking every operation of its kind — and one kind\'s through '
        '(kind, ts) without a sort (EXPLAIN QUERY PLAN).',
    run: watchedOutboxIsIndexed,
  ),
  const Scenario(
    id: 'P26',
    title: "A server's Retry-After is waited for",
    expectation:
        'A PUT answered 503 with Retry-After: $probeRetryAfterSeconds is sent '
        'again no sooner than $probeRetryAfterSeconds s later — not after the '
        "engine's own backoff — and the wait costs the operation no attempt.",
    run: retryAfterIsHonoured,
  ),
  const Scenario(
    id: 'P27',
    title: 'A token that expires mid-pull costs one renewal, not the pull',
    expectation:
        '$probeExpiryRows rows pulled $probeExpiryPageSize a page, page 2 '
        'answered 401: one renewal, page 2 asked for again with the new '
        'token, then page 3 — not page 1 again — and every row stored once.',
    run: expiryMidPullResumes,
  ),
  const Scenario(
    id: 'P28',
    title: 'Live updates refused for an expired sign-in renew it',
    expectation:
        'The live feed (/ws) refuses a token the server has forgotten '
        '(4401): the listener asks onRefused to sign in again and connects '
        'at once with the new token — one refusal, one renewal, connected. '
        'The demo backend only (the one in memory has no feed).',
    run: refusedFeedRenewsItsSignIn,
  ),
  const Scenario(
    id: 'P29',
    title: 'A wake during a full resync joins it and catches up',
    expectation:
        'While a full resync holds on notes, another device writes a todo '
        'and its wake asks for todos: no pull beside the resync, and once '
        'it is over one more pull of todos — the resync had pulled them '
        'already — brings the new todo.',
    run: wakeDuringResyncCatchesUp,
  ),
  const Scenario(
    id: 'P30',
    title: 'Two engines on one database each send their own kinds',
    expectation:
        'The todos\' engine and the readings\' batch engine share the '
        'database, the readings\' made second, both sending right after a '
        'write: the todo goes out through its engine and the readings '
        'through theirs, and the todos\' full resync leaves the reading the '
        'server refused queued — no PUT /readings from it.',
    run: enginesSendTheirOwnKinds,
  ),
  const Scenario(
    id: 'P31',
    title: 'A damaged search index is its user\'s',
    expectation:
        'With user A\'s notes index damaged — that one table — user B '
        'signs in, indexes and searches as usual; A\'s search answers from '
        'the todos and names the notes, and the next pass builds them again. '
        'simulateDamage does the same without touching a table.',
    run: damagedIndexIsItsUsers,
  ),
  const Scenario(
    id: 'P32',
    title: 'The same edit on both sides settles itself',
    expectation:
        'Another device ticks a todo and this one ticks it too, on the '
        'version before, with its conflicts put before the user: the 409 is '
        'settled without a question and without a forced PUT, and the row '
        'is the server\'s. Two different titles are still asked about.',
    run: sameEditOnBothSidesSettles,
  ),
  const Scenario(
    id: 'P33',
    title: 'One kind\'s old edits are given up alone',
    expectation:
        'With old label edits, old todo edits and a newer label edit queued, '
        'purgeOlderThan(kinds: {labels}) gives up the old label edits and '
        'their metadata in one transaction read through (kind, ts), and '
        'leaves the todos\' and the newer label edit queued.',
    run: oneKindsOldEditsGiveUpAlone,
  ),
  const Scenario(
    id: 'P34',
    title: 'A wake names the device that wrote the change',
    expectation:
        'This device writes a todo and another device writes one: the live '
        'feed\'s wake of the first names this device — its own write, no '
        'pull needed — and the second names the other device. Needs the '
        'demo\'s backend.',
    run: wakeNamesItsWriter,
  ),
  // The edge-cases round of 2026-10-02: ids, titles and payloads of every
  // shape, pages of any size, a server that forgets or answers late, three
  // devices, one conflict answered twice, one id created twice.
  ...edgeRoundProbes,
  // The wake listener's two handlers through a session's own sync: back on
  // screen, the network back — cases L4 and L5.
  ...wakeListenerScenarios,
  // The review of 2026-09-28's edge cases, and the proofs of 2026-09-27's
  // fixes a browser can run.
  ...edgeScenarios,
];

const _failedSyncs = 6;

// ---------------------------------------------------------------------------
// K1-1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _deferredConflictDoesNotSpin(
  ScenarioContext ctx,
) async {
  // Bounds the damage if the push loop spins: the 31st request fails locally.
  final client = RecordingClient(maxRequests: 30, inner: ctx.client);
  final engine = _engine(
    ctx,
    client,
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      conflictResolver: (_) async => const DeferResolution(),
    ),
  );

  try {
    final synced = await _createAndSync(
      ctx,
      engine,
      title: 'Deferred conflict',
    );
    await _editLocally(
      ctx,
      _copy(synced, title: 'Edited offline'),
      base: synced,
      changedFields: {'title'},
    );
    await _serverSidePriorityChange(ctx, synced.id, priority: 1);

    final path = '/$_kind/${synced.id}';
    final pushesBefore = client.count('PUT', path);
    final stopwatch = Stopwatch()..start();
    Object? error;
    try {
      await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    } catch (e) {
      error = e;
    }
    final pushes = client.count('PUT', path) - pushesBefore;
    final pending = (await ctx.db.takeOutbox()).length;

    if (pushes == 1 && !client.guardTripped && error == null) {
      return ScenarioOutcome.pass(
        'sync() finished in ${stopwatch.elapsedMilliseconds} ms after 1 push; '
        '$pending operation(s) left in the outbox for the next sync.',
      );
    }
    return ScenarioOutcome.fail(
      'The same conflicting operation was pushed $pushes times inside ONE '
      'sync() call. The loop only stopped because the scenario guard cut the '
      'connection after 30 requests (guard tripped: ${client.guardTripped}); '
      'without it sync() never returns and the server is hit continuously.',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _explicitClearSurvivesConflict(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  // Default configuration: ConflictStrategy.autoPreserve.
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    final synced = await _createAndSync(
      ctx,
      engine,
      title: 'Clear my description',
      description: 'old server note',
    );

    // The user clears the description while offline...
    await _editLocally(
      ctx,
      _copy(synced, clearDescription: true),
      base: synced,
      changedFields: {'description'},
    );
    // ...and meanwhile another client changes the priority on the server.
    await _serverSidePriorityChange(ctx, synced.id, priority: 1);

    final stats = await engine.sync();
    if (stats.conflicts == 0) {
      return const ScenarioOutcome.fail(
        'Inconclusive: the backend reported no conflict, so the merge never '
        'ran.',
      );
    }

    final local = await _localTodo(ctx, synced.id);
    final server = await _serverTodo(ctx, synced.id);
    final localDescription = local?.description;
    final serverDescription = server['description'];
    final serverPriority = server['priority'];

    final evidence =
        'conflicts=${stats.conflicts}, resolved=${stats.conflictsResolved}; '
        'local description=${_show(localDescription)}, '
        'server description=${_show(serverDescription)}, '
        'server priority=$serverPriority.';

    if (localDescription == null &&
        serverDescription == null &&
        serverPriority == 1) {
      return ScenarioOutcome.pass(
        'The cleared field stayed cleared and the concurrent server change '
        'was kept. $evidence',
      );
    }
    return ScenarioOutcome.fail(
      'The description the user deliberately cleared came back after the '
      'merge. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _idLessListsDoNotDuplicate(ScenarioContext ctx) async {
  Map<String, Object?> payload(List<Object?> checklist) => {
    'id': 'todo-1',
    'checklist': checklist,
  };

  var checklist = <Object?>[
    <String, Object?>{'text': 'milk', 'done': false},
  ];
  final sizes = <int>[];

  for (var round = 0; round < 4; round++) {
    // Both sides hold an equal, separately decoded copy — exactly what a
    // client and a server have after a JSON round trip.
    final local = payload(_jsonCopy(checklist));
    final server = payload(_jsonCopy(checklist));
    final merged = ConflictUtils.preservingMerge(
      local,
      server,
      changedFields: {'checklist'},
    );
    checklist = merged.data['checklist']! as List<Object?>;
    sizes.add(checklist.length);
  }

  if (sizes.every((size) => size == 1)) {
    return ScenarioOutcome.pass(
      'Checklist length over 4 conflict rounds: $sizes.',
    );
  }
  return ScenarioOutcome.fail(
    'A one-item checklist grew to $sizes over 4 conflict rounds: equal '
    'objects are compared by identity, so every round appends duplicates.',
  );
}

// ---------------------------------------------------------------------------
// K1-4
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _idsAreEncodedIntoTheUrl(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 20, inner: ctx.client);
  final transport = _transport(ctx, client);
  final now = DateTime.now().toUtc();
  final hashId = 'scenario-${_uuid.v4().substring(0, 8)}-a#b';

  try {
    await transport.push([
      UpsertOp(
        opId: _uuid.v4(),
        kind: _kind,
        id: hashId,
        localTimestamp: now,
        payloadJson: {
          'id': hashId,
          'title': 'Id with a hash',
          'completed': false,
          'priority': 3,
          'updated_at': now.toIso8601String(),
        },
      ),
    ]);
    final upsert = client.requests.last;
    final upsertTarget = Uri.decodeComponent(upsert.url.pathSegments.last);
    final upsertOk = upsertTarget == hashId && upsert.url.fragment.isEmpty;

    final requestsBeforeDots = client.requests.length;
    final dotsResult = await transport.push([
      DeleteOp(opId: _uuid.v4(), kind: _kind, id: '..', localTimestamp: now),
    ]);
    final dotRequests = client.requests.skip(requestsBeforeDots).toList();
    final dotsOk =
        dotRequests.isEmpty && dotsResult.results.single.result is PushError;

    // `runtimeType` is minified in release web builds, so name it explicitly.
    final dotsOutcome = dotsResult.results.single.result is PushError
        ? 'a PushError'
        : 'a non-error result';
    final dotsEvidence = dotRequests.isEmpty
        ? 'no request sent, reported as $dotsOutcome'
        : dotRequests.map((r) => '${r.method} <${r.url}>').join(', ');
    final evidence =
        'id "$hashId" -> ${upsert.method} <${upsert.url}> which targets the '
        'resource "$upsertTarget" | id ".." -> $dotsEvidence';

    // Best-effort cleanup of whatever entity the upsert really created.
    await ctx.delete(
      upsert.url.removeFragment(),
      headers: {...ctx.authorization, 'X-Force-Delete': 'true'},
    );

    if (upsertOk && dotsOk) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Requests were addressed to the wrong resource. $evidence',
    );
  } finally {
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-6
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _stalledServerIsBounded(ScenarioContext ctx) async {
  const stall = Duration(seconds: 6);
  const bound = Duration(seconds: 1);

  final client = RecordingClient(maxRequests: 5, inner: ctx.client);
  final transport = _transport(ctx, client, requestTimeout: bound);

  try {
    // A request that fails instantly (server down, CORS) is not a timeout.
    if (!await transport.health()) {
      return const ScenarioOutcome.fail(
        'Inconclusive: the backend is not reachable, so a stall cannot be '
        'simulated.',
      );
    }

    // Armed with the scenario's token: the delay is this user's, and so is
    // the health probe it stalls.
    await _simulate(ctx, 'delay', {
      'milliseconds': stall.inMilliseconds,
      'requests': 1,
    });

    final stopwatch = Stopwatch()..start();
    final healthy = await transport.health();
    final elapsed = stopwatch.elapsed;

    final evidence =
        'Server stalled for ${stall.inSeconds} s, request bound '
        '${bound.inSeconds} s, health() returned $healthy after '
        '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s.';

    final timedOut = !healthy && elapsed >= bound * 0.8 && elapsed < bound * 2;
    if (timedOut) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The client waited for as long as the server stalled — a server that '
      'never answers would block sync() forever. $evidence',
    );
  } finally {
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-7
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _zoneLessTimestampsKeepTheCursor(
  ScenarioContext ctx,
) async {
  const zoneLess = '2024-01-01T10:00:00.000';
  final expected = DateTime.utc(2024, 1, 1, 10);
  final offset = DateTime(2024, 1, 1, 10).timeZoneOffset;

  final item = <String, Object?>{
    'id': 'zone-less-1',
    'title': 'From a server without time zones',
    'completed': false,
    'priority': 3,
    'updated_at': zoneLess,
  };

  await _pullOnce(ctx, _FixedPageTransport([item]));
  final cursor = await ctx.db.getCursor(_kind);

  final evidence =
      'Device UTC offset ${_signed(offset)}; server sent "$zoneLess"; cursor '
      'stored as ${cursor?.ts.toUtc().toIso8601String()} (expected '
      '${expected.toIso8601String()}).';

  if (cursor != null && cursor.ts.isAtSameMomentAs(expected)) {
    final note = offset == Duration.zero
        ? ' (This device runs in UTC, where a time-zone shift cannot show.)'
        : '';
    return ScenarioOutcome.pass('$evidence$note');
  }
  return ScenarioOutcome.fail(
    'The cursor moved by the device UTC offset. West of UTC it jumps ahead '
    'and rows in the gap are skipped until the next full resync. $evidence',
  );
}

// ---------------------------------------------------------------------------
// K1-7c
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _emptyPageWithNextTokenIsFollowed(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    // Two todos that exist on the server only: the client has to pull them.
    final ids = <String>[];
    for (final title in [
      'Behind the empty page 1',
      'Behind the empty page 2',
    ]) {
      final id = 'scenario-${_uuid.v4()}';
      ids.add(id);
      final response = await ctx.post(
        Uri.parse('${ctx.backendUrl}/$_kind'),
        headers: {...ctx.authorization, 'Content-Type': 'application/json'},
        body: jsonEncode({'id': id, 'title': title}),
      );
      if (response.statusCode >= 300) {
        throw StateError('creating a todo failed: ${response.statusCode}');
      }
    }

    await _simulate(ctx, 'empty_page', {'pages': 1});
    await engine.sync(pushKinds: const {}, pullKinds: {_kind});

    final pulls = client.requests
        .where((r) => r.method == 'GET' && r.url.path.endsWith('/$_kind'))
        .toList();
    final followed = pulls.any(
      (r) => r.url.queryParameters['pageToken'] == 'after-the-empty-page',
    );
    final local = [
      for (final id in ids)
        if (await _localTodo(ctx, id) != null) id,
    ];

    final evidence =
        'The first page was empty with nextPageToken="after-the-empty-page"; '
        'the client sent ${pulls.length} list request(s), followed the '
        'token: $followed; ${local.length} of ${ids.length} server rows '
        'arrived locally.';

    if (followed && local.length == ids.length) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The pull stopped at the empty page. Rows behind it are never '
      'downloaded: the cursor does not move, so every later sync stops at '
      'the same place. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-8
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _bareConflictIsNotResolved(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  // Default configuration: ConflictStrategy.autoPreserve.
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Original title');
    await _editLocally(
      ctx,
      _copy(synced, title: 'Edited offline'),
      base: synced,
      changedFields: {'title'},
    );

    await _simulate(ctx, 'bare_conflict', {'requests': 1});
    final requestsBefore = client.requests.length;
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});

    final forced = client.requests
        .skip(requestsBefore)
        .where((r) => r.headers.containsKey('X-Force-Update'))
        .length;
    final queuedAfterFirst = (await ctx.db.takeOutbox()).length;
    final serverAfterFirst = (await _serverTodo(ctx, synced.id))['title'];

    // Nothing is simulated any more: the queued edit must simply go through.
    final retry = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final queuedAfterRetry = (await ctx.db.takeOutbox()).length;
    final serverAfterRetry = (await _serverTodo(ctx, synced.id))['title'];

    final evidence =
        'Server answered 409 {"error":"conflict"}. First sync: '
        'conflicts=${stats.conflicts}, resolved=${stats.conflictsResolved}, '
        'errors=${stats.errors}, forced overwrites sent=$forced, '
        '$queuedAfterFirst op(s) still queued, server title='
        '"$serverAfterFirst". Next sync: pushed=${retry.pushed}, '
        '$queuedAfterRetry op(s) queued, server title="$serverAfterRetry".';

    final treatedAsError =
        stats.conflicts == 0 &&
        stats.errors == 1 &&
        forced == 0 &&
        queuedAfterFirst == 1 &&
        serverAfterFirst == 'Original title';
    final delivered =
        retry.pushed == 1 &&
        queuedAfterRetry == 0 &&
        serverAfterRetry == 'Edited offline';

    if (treatedAsError && delivered) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The error body was taken for the server\'s record: a conflict was '
      '"resolved" against data the server never sent, and the result was '
      'forced onto the server past its version check. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-10
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _ownEditsDoNotConflict(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  // Every conflict in this scenario is spurious, so count them instead of
  // letting autoPreserve resolve them out of sight.
  var conflicts = 0;
  final engine = _engine(
    ctx,
    client,
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      conflictResolver: (_) async {
        conflicts++;
        return const AcceptClient();
      },
    ),
  );

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Mine alone');

    await _editLikeTheApp(ctx, synced.id, title: 'First edit');
    await engine.sync();
    final afterOneEdit = conflicts;

    await _editLikeTheApp(ctx, synced.id, title: 'Second edit');
    await _editLikeTheApp(ctx, synced.id, title: 'Third edit');
    await engine.sync();
    final afterTwoQuickEdits = conflicts - afterOneEdit;

    final server = await _serverTodo(ctx, synced.id);
    final pending = (await ctx.db.takeOutbox()).length;
    final evidence =
        'Conflicts after one edit: $afterOneEdit; after two quick edits in '
        'one sync: $afterTwoQuickEdits; server title="${server['title']}"; '
        '$pending operation(s) left in the outbox.';

    if (conflicts == 0 && server['title'] == 'Third edit' && pending == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The server rejected this client\'s own edits as conflicts although '
      'nobody else wrote to the todo. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

/// Edits the way `TodoRepository.update` does: the new row is stamped with
/// "now", and the version that was edited is passed as the base.
Future<void> _editLikeTheApp(
  ScenarioContext ctx,
  String id, {
  required String title,
}) async {
  final before = (await _localTodo(ctx, id))!;
  await _writer(ctx).replaceAndEnqueue(
    Todo(
      id: before.id,
      title: title,
      description: before.description,
      completed: before.completed,
      priority: before.priority,
      dueDate: before.dueDate,
      updatedAt: DateTime.now().toUtc(),
    ),
    baseUpdatedAt: before.updatedAt,
    changedFields: {'title'},
  );
}

Future<void> _pullOnce(ScenarioContext ctx, TransportAdapter transport) async {
  final engine = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: transport,
    tables: [todoSyncTable(ctx.db)],
  );
  try {
    await engine.sync(pushKinds: const {}, pullKinds: {_kind});
  } finally {
    engine.dispose();
  }
}

/// Serves one fixed page for every pull; everything else is unused.
class _FixedPageTransport implements TransportAdapter {
  new(this._items);

  final List<Map<String, Object?>> _items;
  var _served = false;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    if (_served) return const PullPage(items: []);
    _served = true;
    return PullPage(items: _items);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async =>
      const BatchPushResult(results: []);

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

// ---------------------------------------------------------------------------
// K1-11
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _outagesDoNotParkWrites(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  const config = SyncConfig();
  RestTransport transportTo(String url) => RestTransport(
    base: Uri.parse(url),
    token: ctx.bearer,
    client: client,
    maxRetries: 0,
    backoffMin: const Duration(milliseconds: 1),
    requestTimeout: const Duration(seconds: 2),
  );
  SyncEngine<AppDatabase> engineFor(String url) => SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: transportTo(url),
    tables: [todoSyncTable(ctx.db)],
    config: config,
  );

  // Nothing listens on the discard port: what a device without a network
  // sees from the browser's point of view.
  final offline = engineFor('http://localhost:9');
  final online = engineFor(ctx.backendUrl);

  try {
    // The first sync of a database is a full resync; do it while online.
    await online.sync();

    final now = DateTime.now().toUtc();
    final todo = Todo(
      id: 'scenario-${_uuid.v4()}',
      title: 'Written without a connection',
      updatedAt: now,
    );
    await _writer(ctx).insertAndEnqueue(todo, localTimestamp: now);

    Future<void> failing(SyncEngine<AppDatabase> engine) async {
      for (var i = 0; i < _failedSyncs; i++) {
        try {
          await engine.sync(pushKinds: {_kind}, pullKinds: const {});
        } catch (_) {
          // A transport may throw instead of reporting per operation.
        }
      }
    }

    await failing(offline);
    final stuckAfterOffline = (await online.getStuckOperations()).length;

    await _simulate(ctx, 'fail_writes', {
      'status': 401,
      'requests': _failedSyncs,
    });
    await failing(online);
    await _simulate(ctx, 'fail_writes', {'status': 401, 'requests': 0});
    final stuckAfter401 = (await online.getStuckOperations()).length;

    final attempts = await ctx.db
        .customSelect('SELECT try_count FROM sync_outbox')
        .get();
    final tryCount = attempts.isEmpty
        ? null
        : attempts.first.read<int>('try_count');

    final recovery = await online.sync(pushKinds: {_kind}, pullKinds: const {});
    final queued = (await ctx.db.takeOutbox(limit: 10)).length;
    final response = await ctx.get(
      Uri.parse('${ctx.backendUrl}/$_kind/${todo.id}'),
      headers: ctx.authorization,
    );

    final evidence =
        '$_failedSyncs syncs without a network, then $_failedSyncs syncs '
        'answered 401 (budget: ${config.maxOutboxTryCount} attempts). Counted '
        'attempts afterwards: ${tryCount ?? 'op gone'}; reported stuck: '
        '$stuckAfterOffline after the outage, $stuckAfter401 after the 401s. '
        'First healthy sync: pushed=${recovery.pushed}, $queued op(s) still '
        'queued, server has the todo: ${response.statusCode == 200}.';

    if (recovery.pushed == 1 &&
        queued == 0 &&
        response.statusCode == 200 &&
        stuckAfterOffline == 0 &&
        stuckAfter401 == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The write was parked as "stuck" although nothing was wrong with it: it '
      'is never sent again unless the app calls retryStuckOperations(). '
      '$evidence',
    );
  } finally {
    offline.dispose();
    online.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K2-43
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _remoteDeleteArrives(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    final synced = await _createAndSync(
      ctx,
      engine,
      title: 'Deleted elsewhere',
    );

    // Another device deletes the todo.
    final deleted = await ctx.delete(
      Uri.parse('${ctx.backendUrl}/$_kind/${synced.id}'),
      headers: ctx.authorization,
    );
    if (deleted.statusCode >= 300) {
      throw StateError('DELETE failed: ${deleted.statusCode}');
    }

    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    final local = await _localTodo(ctx, synced.id);
    final visible =
        await (ctx.db.select(ctx.db.todos)..where(
              (t) =>
                  t.id.equals(synced.id) &
                  t.deletedAt.isNull() &
                  t.deletedAtLocal.isNull(),
            ))
            .get();

    final evidence =
        'The server answered the DELETE with ${deleted.statusCode}; the pull '
        'brought ${stats.pulled} row(s); local deletedAt='
        '${local?.deletedAt?.toIso8601String()}; still shown by the app: '
        '${visible.isNotEmpty}.';

    if (local?.deletedAt != null && visible.isEmpty) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The todo was deleted on the server, but this device never hears about '
      'it and keeps showing it: the pull did not deliver the tombstone. '
      '$evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-13
// ---------------------------------------------------------------------------

/// Creates a todo on the server only, as another device would.
Future<String> _createOnServer(ScenarioContext ctx, String title) async {
  final id = 'scenario-${_uuid.v4()}';
  final response = await ctx.post(
    Uri.parse('${ctx.backendUrl}/$_kind'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode({'id': id, 'title': title}),
  );
  if (response.statusCode >= 300) {
    throw StateError('creating a todo failed: ${response.statusCode}');
  }
  return id;
}

Future<ScenarioOutcome> _poisonedRowIsSkipped(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());
  final reported = <String>[];
  final subscription = engine.events.listen((event) {
    if (event is SyncErrorEvent && event.error is ParseException) {
      reported.add((event.error as ParseException).message);
    }
  });

  try {
    final ids = [
      await _createOnServer(ctx, 'Next to a broken row 1'),
      await _createOnServer(ctx, 'Next to a broken row 2'),
    ];
    // The bad row is there for the next three pulls: a client that gives up
    // on it fails all three and never gets past it.
    await _simulate(ctx, 'poison_row', {'lists': 3, 'kind': _kind});

    final failures = <String>[];
    for (var i = 0; i < 3; i++) {
      try {
        await engine.sync(pushKinds: const {}, pullKinds: {_kind});
      } catch (e) {
        failures.add('$e'.split('\n').first);
      }
    }
    await _simulate(ctx, 'poison_row', {'lists': 0});
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final arrived = [
      for (final id in ids)
        if (await _localTodo(ctx, id) != null) id,
    ];
    final evidence =
        'The server sent an unreadable row in front of the real ones in 3 '
        'pulls: ${failures.length} of them failed, ${arrived.length} of '
        '${ids.length} good rows arrived, the bad row was reported '
        '${reported.length} time(s).';

    if (failures.isEmpty &&
        arrived.length == ids.length &&
        reported.isNotEmpty) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'One row the app cannot read takes the whole page down. The cursor '
      'only moves when a page was stored, so every later sync fails at the '
      'same place: this kind never syncs again. $evidence '
      '${failures.isEmpty ? '' : 'First failure: ${failures.first}'}',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-14
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _interruptedResyncResumes(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 3000, inner: ctx.client);
  // Small pages, so that the download has several of them.
  final engine = _engine(ctx, client, config: const SyncConfig(pageSize: 2));

  List<String?> sinceOfLists(int from) => [
    for (final r in client.requests.skip(from))
      if (r.method == 'GET' && r.url.path.endsWith('/$_kind'))
        r.url.queryParameters['updatedSince'],
  ];
  bool isEpoch(String? since) =>
      since == null || DateTime.parse(since).millisecondsSinceEpoch == 0;

  try {
    for (var i = 0; i < 5; i++) {
      await _createOnServer(ctx, 'Row $i of a long download');
    }

    // A push-only sync on a new database must not pull anything.
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final listsByPushOnly = sinceOfLists(0).length;

    // The full resync: the first page arrives, the second request fails.
    await _simulate(ctx, 'fail_lists', {'after': 1, 'requests': 1});
    var interrupted = false;
    try {
      await engine.sync();
    } catch (_) {
      interrupted = true;
    }
    await _simulate(ctx, 'fail_lists', {'requests': 0});
    final rowsAfterInterruption =
        (await ctx.db.select(ctx.db.todos).get()).length;

    final retryFrom = client.requests.length;
    await engine.sync();
    final retry = sinceOfLists(retryFrom);
    final restarted = retry.isNotEmpty && isEpoch(retry.first);

    final evidence =
        'A push-only sync on a new database sent $listsByPushOnly list '
        'request(s). The full resync was interrupted: $interrupted, with '
        '$rowsAfterInterruption row(s) stored. The next sync began at '
        'updatedSince=${retry.isEmpty ? '-' : retry.first} and needed '
        '${retry.length} list request(s).';

    if (listsByPushOnly == 0 &&
        interrupted &&
        rowsAfterInterruption > 0 &&
        !restarted) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The resync throws away what it had already downloaded and starts '
      'from the beginning — on a connection that drops now and then it may '
      'never finish — or a push-only sync downloaded every table. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K2-48
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _notFoundUpsertIsNotDropped(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Original title');
    await _editLocally(
      ctx,
      _copy(synced, title: 'An edit the server will not find'),
      base: synced,
      changedFields: {'title'},
    );

    await _simulate(ctx, 'fail_writes', {
      'status': 404,
      'requests': 1,
      'id': synced.id,
    });
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await _simulate(ctx, 'fail_writes', {'status': 404, 'requests': 0});

    final queued = (await ctx.db.takeOutbox(limit: 10)).length;
    final server = await _serverTodo(ctx, synced.id);
    final evidence =
        'The server answered the edit with 404. errors=${stats.errors}, '
        'pushed=${stats.pushed}, $queued op(s) still queued, server title='
        '"${server['title']}".';

    if (stats.errors == 1 && queued == 1) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The edit was acknowledged like a success and removed from the queue: '
      'the server never got it and nothing tells the user. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K2-49
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _discardRestoresTheRow(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  const config = SyncConfig();
  final engine = _engine(ctx, client, config: config);

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Server version');
    await _editLocally(
      ctx,
      _copy(synced, title: 'The edit that was given up'),
      base: synced,
      changedFields: {'title'},
    );

    await _simulate(ctx, 'fail_writes', {
      'status': 422,
      'requests': 100,
      'id': synced.id,
    });
    for (var i = 0; i < config.maxOutboxTryCount; i++) {
      await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    }
    await _simulate(ctx, 'fail_writes', {'status': 422, 'requests': 0});
    final stuck = (await engine.getStuckOperations()).length;

    await engine.dropStuckOperations();

    final local = await _localTodo(ctx, synced.id);
    final queued = (await ctx.db.takeOutbox(limit: 10)).length;
    final evidence =
        'Stuck before discarding: $stuck. After: $queued op(s) queued, the '
        'local title is "${local?.title}" (the server has "Server version").';

    if (stuck == 1 && queued == 0 && local?.title == 'Server version') {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The operation is gone but its effect is still in the local row: the '
      'item differs from the server while nothing marks it as unsent, so it '
      'looks synced. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-15
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _unreadableConflictDoesNotBlockTheKind(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 120, inner: ctx.client);
  // serverWins reads the conflicting record right away (`fromJson`).
  final engine = _engine(
    ctx,
    client,
    config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
  );
  String? poisonedId;

  try {
    final good = await _createAndSync(ctx, engine, title: 'Readable conflict');
    final bad = await _createAndSync(ctx, engine, title: 'Unreadable conflict');
    poisonedId = bad.id;

    // Another device edits both; this one edits both as well.
    await _serverSidePriorityChange(ctx, good.id, priority: 1);
    await _serverSidePriorityChange(ctx, bad.id, priority: 1);
    await _editLocally(
      ctx,
      _copy(good, title: 'Local edit of the readable one'),
      base: good,
      changedFields: {'title'},
    );
    await _editLocally(
      ctx,
      _copy(bad, title: 'Local edit of the unreadable one'),
      base: bad,
      changedFields: {'title'},
    );
    // Something new on the server, to see whether the pull still runs.
    final fresh = await _createOnServer(ctx, 'Arrives by pull');

    // What the server says about `bad` in its 409 is not a record the app
    // can read.
    await _simulate(ctx, 'poison_conflict', {'id': bad.id, 'requests': 20});

    var threw = false;
    try {
      await engine.sync();
    } catch (_) {
      threw = true;
    }

    final queued = [for (final op in await ctx.db.takeOutbox(limit: 10)) op.id];
    final goodLocal = await _localTodo(ctx, good.id);
    final pulled = await _localTodo(ctx, fresh) != null;
    final resolvedStillQueued = queued.contains(good.id)
        ? ', among them the conflict that WAS resolved'
        : '';
    final evidence =
        'sync() ${threw ? 'threw' : 'completed'}. Still queued: '
        '${queued.length} op(s)$resolvedStillQueued. The readable item has '
        'priority ${goodLocal?.priority} (server: 1). The new server row '
        '${pulled ? 'arrived' : 'did not arrive'}.';

    if (!threw &&
        queued.length == 1 &&
        queued.single == bad.id &&
        goodLocal?.priority == 1 &&
        pulled) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'One conflict the app cannot resolve fails the sync of the whole kind '
      '— on every attempt, because it is never counted as one: the conflict '
      'resolved next to it stays queued (and is resolved again, and again), '
      'and nothing is pulled. $evidence',
    );
  } finally {
    if (poisonedId != null) {
      await _simulate(ctx, 'poison_conflict', {
        'id': poisonedId,
        'requests': 0,
      });
    }
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K2-50
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _fullResyncWaitsForThePush(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 200, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());

  try {
    await engine.sync();

    final now = DateTime.now().toUtc();
    final todo = Todo(
      id: 'scenario-${_uuid.v4()}',
      title: 'Sent once',
      updatedAt: now,
    );
    await _writer(ctx).insertAndEnqueue(todo, localTimestamp: now);

    // The server takes its time with the next request — the push.
    await _simulate(ctx, 'delay', {'milliseconds': 1500, 'requests': 1});

    // What `pushOnEnqueue` does after a local write…
    final pushOnly = engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    // A write with a client-made id is a `PUT /todos/<id>`.
    final sentBeforeFullSync = client.count('PUT', '/$_kind/${todo.id}');
    // …and a full resync (the periodic one, "Full resync" in the sync panel,
    // a new database's first sync) while that request is still out.
    final full = engine.fullResync();

    await Future.wait([
      pushOnly.then<void>((_) {}, onError: (Object _) {}),
      full.then<void>((_) {}, onError: (Object _) {}),
    ]);

    final sent = client.count('PUT', '/$_kind/${todo.id}');
    final queued = (await ctx.db.takeOutbox(limit: 10)).length;
    final evidence =
        'The item was sent $sent time(s) ($sentBeforeFullSync before the '
        'full resync started); $queued op(s) left in the queue.';

    if (sentBeforeFullSync == 1 && sent == 1 && queued == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The full resync pushed an operation that a push under way had '
      'already taken from the queue: the same write reached the server '
      'twice, at the same time. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _streamsFollowASync(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engine(ctx, client, config: const SyncConfig());
  final seen = <int>[];
  final subscription = ctx.db.watchOutboxCount().listen(seen.add);

  Future<bool> reports(int expected) async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (seen.isEmpty || seen.last != expected) {
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return true;
  }

  try {
    // The first sync of a database is a full resync; get it out of the way.
    await engine.sync();
    await reports(0);

    final now = DateTime.now().toUtc();
    await _writer(ctx).insertAndEnqueue(
      Todo(
        id: 'scenario-${_uuid.v4()}',
        title: 'Watched while it syncs',
        updatedAt: now,
      ),
      localTimestamp: now,
    );
    final sawTheWrite = await reports(1);

    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final sawTheSync = await reports(0);
    final reallyQueued = (await ctx.db.takeOutbox(limit: 10)).length;

    final evidence =
        'The pending-count stream reported $seen (expected to end 1, 0); the '
        'sync pushed ${stats.pushed} operation(s) and the outbox really holds '
        '$reallyQueued.';

    if (sawTheWrite && sawTheSync && stats.pushed == 1 && reallyQueued == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The sync went through, but what the UI watches never heard about it: '
      'labels and counters stay as they were until the app is restarted. '
      '$evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// D1
// ---------------------------------------------------------------------------

/// The name of the scratch database that plays the second device.
const _deviceBDatabase = 'docs_example_scenarios_device_b';

Future<ScenarioOutcome> _twoDevicesShareOneBackend(ScenarioContext ctx) async {
  // A second database is *all* that makes a second device: same code, same
  // backend, separate local storage. In the app this is what `?device=B`
  // does.
  final deviceB = AppDatabase.open(name: _deviceBDatabase);
  final clientA = RecordingClient(maxRequests: 80, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 80, inner: ctx.client);

  SyncEngine<AppDatabase> engineFor(AppDatabase db, RecordingClient client) =>
      SyncEngine<AppDatabase>(
        db: db,
        transport: _transport(ctx, client),
        tables: [todoSyncTable(db), noteSyncTable(db)],
      );

  final engineA = engineFor(ctx.db, clientA);
  final engineB = engineFor(deviceB, clientB);

  try {
    await _wipe(deviceB);

    final now = DateTime.now().toUtc();
    final suffix = _uuid.v4();
    final todo = Todo(
      id: 'scenario-todo-$suffix',
      title: 'Written on device A',
      updatedAt: now,
    );
    final note = Note(
      id: 'scenario-note-$suffix',
      title: 'Note from device A',
      body: 'Body from device A',
      updatedAt: now,
    );

    // 1. A creates both kinds and pushes them.
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(todoSyncTable(ctx.db))
        .insertAndEnqueue(todo, localTimestamp: now);
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(noteSyncTable(ctx.db))
        .insertAndEnqueue(note, localTimestamp: now);
    await engineA.sync();

    // 2. B pulls and must have both rows.
    await engineB.sync();
    final todoOnB = await _todoIn(deviceB, todo.id);
    final noteOnB = await _noteIn(deviceB, note.id);
    if (todoOnB == null || noteOnB == null) {
      return ScenarioOutcome.fail(
        'After device B pulled, it has todo=${todoOnB != null} '
        'note=${noteOnB != null}; both should be there.',
      );
    }

    // 3. B edits the todo and pushes it.
    const editedTitle = 'Edited on device B';
    await SyncWriter<AppDatabase>(deviceB)
        .forTable(todoSyncTable(deviceB))
        .replaceAndEnqueue(
          _copy(todoOnB, title: editedTitle),
          baseUpdatedAt: todoOnB.updatedAt,
          changedFields: {'title'},
        );
    await engineB.sync();

    // 4. A pulls and must see B's edit.
    await engineA.sync();
    final todoBackOnA = await _localTodo(ctx, todo.id);
    if (todoBackOnA?.title != editedTitle) {
      return ScenarioOutcome.fail(
        'Device A still shows "${todoBackOnA?.title}" after pulling; device '
        'B had changed it to "$editedTitle".',
      );
    }

    // 5. A deletes it, B pulls, and B must stop showing it.
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(todoSyncTable(ctx.db))
        .writeAndEnqueueDelete(
          localWrite: () async => (ctx.db.delete(
            ctx.db.todos,
          )..where((t) => t.id.equals(todo.id))).go(),
          id: todo.id,
          baseUpdatedAt: todoBackOnA!.updatedAt,
        );
    await engineA.sync();
    await engineB.sync();

    final afterDelete = await _todoIn(deviceB, todo.id);
    final visibleOnB =
        await (deviceB.select(deviceB.todos)..where(
              (t) =>
                  t.id.equals(todo.id) &
                  t.deletedAt.isNull() &
                  t.deletedAtLocal.isNull(),
            ))
            .get();

    final evidence =
        'Device B received the todo and the note, its edit reached device A, '
        'and after A deleted the todo B holds deletedAt='
        '${afterDelete?.deletedAt?.toIso8601String()} with '
        '${visibleOnB.length} visible row(s).';

    if (visibleOnB.isEmpty) return ScenarioOutcome.pass(evidence);
    return ScenarioOutcome.fail(
      'Device B still shows the todo that device A deleted. $evidence',
    );
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await deviceB.close();
  }
}

Future<Todo?> _todoIn(AppDatabase db, String id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingleOrNull();

Future<Note?> _noteIn(AppDatabase db, String id) =>
    (db.select(db.notes)..where((n) => n.id.equals(id))).getSingleOrNull();

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Removes everything a previous scenario left in the scratch database.
Future<void> wipeScenarioDatabase(AppDatabase db) => _wipe(db);

Future<void> _wipe(AppDatabase db) async {
  await db.delete(db.todos).go();
  await db.delete(db.notes).go();
  await db.customStatement('DELETE FROM sync_outbox');
  await db.customStatement('DELETE FROM sync_outbox_meta');
  await db.customStatement('DELETE FROM sync_cursors');
}

RestTransport _transport(
  ScenarioContext ctx,
  http.Client client, {
  Duration? requestTimeout = const Duration(seconds: 30),
}) => RestTransport(
  base: Uri.parse(ctx.backendUrl),
  token: ctx.bearer,
  client: client,
  // Scenarios must fail fast and deterministically: no retries.
  maxRetries: 0,
  backoffMin: const Duration(milliseconds: 1),
  requestTimeout: requestTimeout,
);

SyncEngine<AppDatabase> _engine(
  ScenarioContext ctx,
  http.Client client, {
  required SyncConfig config,
}) => SyncEngine<AppDatabase>(
  db: ctx.db,
  transport: _transport(ctx, client),
  tables: [todoSyncTable(ctx.db)],
  config: config,
);

SyncEntityWriter<Todo, AppDatabase> _writer(ScenarioContext ctx) =>
    SyncWriter<AppDatabase>(ctx.db).forTable(todoSyncTable(ctx.db));

/// Creates a todo locally, pushes it, and returns the synced local row (which
/// now carries the server's `updated_at`).
Future<Todo> _createAndSync(
  ScenarioContext ctx,
  SyncEngine<AppDatabase> engine, {
  required String title,
  String? description,
}) async {
  final now = DateTime.now().toUtc();
  final todo = Todo(
    id: 'scenario-${_uuid.v4()}',
    title: title,
    description: description,
    updatedAt: now,
  );
  await _writer(ctx).insertAndEnqueue(todo, localTimestamp: now);
  await engine.sync();
  return (await _localTodo(ctx, todo.id))!;
}

Future<void> _editLocally(
  ScenarioContext ctx,
  Todo edited, {
  required Todo base,
  required Set<String> changedFields,
}) => _writer(ctx).replaceAndEnqueue(
  edited,
  baseUpdatedAt: base.updatedAt,
  changedFields: changedFields,
);

/// `Todo.copyWith` cannot clear a nullable field, so build the copy by hand.
Todo _copy(Todo todo, {String? title, bool clearDescription = false}) => Todo(
  id: todo.id,
  title: title ?? todo.title,
  description: clearDescription ? null : todo.description,
  completed: todo.completed,
  priority: todo.priority,
  dueDate: todo.dueDate,
  updatedAt: todo.updatedAt,
  deletedAt: todo.deletedAt,
  deletedAtLocal: todo.deletedAtLocal,
);

/// Another client changes the todo on the server, bumping its `updated_at`.
Future<void> _serverSidePriorityChange(
  ScenarioContext ctx,
  String id, {
  required int priority,
}) async {
  final response = await ctx.post(
    Uri.parse('${ctx.backendUrl}/simulate/prioritize'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode({'id': id, 'priority': priority}),
  );
  if (response.statusCode != 200) {
    throw StateError(
      'simulate/prioritize failed: ${response.statusCode} ${response.body}',
    );
  }
}

/// Arms one of the backend's `POST /simulate/<what>` switches — for the
/// scenario's user, whose token it carries: only that user's requests use it
/// up, and a `requests: 0` disarms nobody else's.
Future<void> _simulate(
  ScenarioContext ctx,
  String what,
  Map<String, Object?> body,
) async {
  final response = await ctx.post(
    Uri.parse('${ctx.backendUrl}/simulate/$what'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode(body),
  );
  if (response.statusCode != 200) {
    throw StateError(
      'simulate/$what failed: ${response.statusCode} ${response.body}',
    );
  }
}

Future<Todo?> _localTodo(ScenarioContext ctx, String id) => (ctx.db.select(
  ctx.db.todos,
)..where((t) => t.id.equals(id))).getSingleOrNull();

Future<Map<String, dynamic>> _serverTodo(ScenarioContext ctx, String id) async {
  final response = await ctx.get(
    Uri.parse('${ctx.backendUrl}/$_kind/$id'),
    headers: ctx.authorization,
  );
  return jsonDecode(response.body) as Map<String, dynamic>;
}

List<Object?> _jsonCopy(List<Object?> value) =>
    jsonDecode(jsonEncode(value)) as List<Object?>;

String _show(Object? value) => value == null ? 'null' : '"$value"';

String _signed(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final hours = offset.inMinutes.abs() ~/ 60;
  final minutes = offset.inMinutes.abs() % 60;
  return '$sign${hours.toString().padLeft(2, '0')}:'
      '${minutes.toString().padLeft(2, '0')}';
}
