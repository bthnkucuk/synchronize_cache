/// The probes of the Sync lab (`P…`): invariants of the sync stack a reader
/// can hold the engine to, each measured — statements, transactions,
/// requests, timings, events, stream emissions — and printed with every
/// number, PASS or FAIL. Their entries are in `syncScenarios`.
///
/// A probe that counts statements opens a database of its own with a
/// [StatementProbe] on it (`ScenarioContext.openDatabase`); the others run
/// on the scratch database like every scenario.
library;

import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/statement_probe.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:search_engine/search_engine.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:uuid/uuid.dart';

const _kind = 'todos';
const _uuid = Uuid();

/// The database the probes that count statements open besides the scratch
/// one.
const _probeDatabase = 'docs_example_scenarios_probe';

/// P18's: the search engine installs triggers, which must not fire in the
/// other probes' counts.
const _searchProbeDatabase = 'docs_example_scenarios_probe_search';

/// P1: operations queued before the outbox is read.
const probeQueuedOps = 5000;

/// P3, P15: operations pushed in one batch.
const probeBatchOps = 25;

/// P4: rows on the server, the page size they are pulled with, and the
/// pages that makes.
const probePullRows = 120;
const probePullPageSize = 50;
const probePullPages =
    (probePullRows + probePullPageSize - 1) ~/ probePullPageSize;

/// P5: edits of one row before a push.
const probeEdits = 5;

/// P6: the debounce of the push after a write.
const probeDebounceMs = 200;
const probeDebounce = Duration(milliseconds: probeDebounceMs);

/// P8: the backoff of the engine's own retries — first, factor, cap.
const probeBackoff = (
  first: Duration(milliseconds: 200),
  factor: 2.0,
  cap: Duration(milliseconds: 800),
);

/// P11: rows on the server, the page size of the full resync, and the
/// pages that makes.
const probeResyncRows = 55;
const probeResyncPageSize = 20;
const probeResyncPages =
    (probeResyncRows + probeResyncPageSize - 1) ~/ probeResyncPageSize;

/// P17: the statements a push of [probeBatchOps] operations may take on top
/// of one per operation.
const probeStatementSlack = 15;

/// P18: documents written in one batch, rows searched, and how long a search
/// over them may take.
const probeIndexedDocs = 1000;
const probeSearchRows = 10000;
const probeSearchBudgetMs = 50;
const probeSearchBudget = Duration(milliseconds: probeSearchBudgetMs);

/// P19: rows another device writes at once — in bursts, so that many share
/// a version — and the page size they are pulled with.
const probeTieBursts = 3;
const probeTieBurst = 20;
const probeTiePageSize = 7;

// ---------------------------------------------------------------------------
// P1
// ---------------------------------------------------------------------------

const _outboxIndexes = [
  'idx_sync_outbox_kind_entity',
  'idx_sync_outbox_kind_ts',
  'idx_sync_outbox_ts',
];

/// P1: on a database created without the outbox indexes, the first sync adds
/// them, and the queue is read through them.
Future<ScenarioOutcome> outboxQueriesAreIndexed(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  try {
    await _wipe(db);
    // A database as versions before the indexes created it.
    for (final index in _outboxIndexes) {
      await db.customStatement('DROP INDEX IF EXISTS $index');
    }
    await engine.sync();
    final indexes = await _indexesOf(db);

    final base = DateTime.utc(2026).microsecondsSinceEpoch;
    await db.batch(
      (b) => b.insertAll(db.syncOutbox, [
        for (var i = 0; i < probeQueuedOps; i++)
          SyncOutboxCompanion.insert(
            opId: 'probe-$i',
            kind: i.isEven ? _kind : 'notes',
            entityId: 'entity-${i % (probeQueuedOps ~/ 3)}',
            op: 'upsert',
            ts: 1700000000000 + i * 37 % 100000,
            payload: Value(jsonEncode({'id': 'entity-$i', 'title': 'x' * 300})),
            baseUpdatedAt: Value(base),
          ),
      ]),
    );

    probe.reset();
    const runs = 20;
    final take = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      await db.takeOutbox(limit: 100, kinds: {_kind}, maxTryCountExclusive: 5);
    }
    take.stop();
    final takeAll = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      await db.takeOutbox(limit: 100, maxTryCountExclusive: 5);
    }
    takeAll.stop();
    // What a push takes: the first operation of each row, the row's others
    // waiting behind it.
    final takeFirsts = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      await db.takeOutbox(
        limit: 100,
        kinds: {_kind},
        maxTryCountExclusive: 5,
        firstPerEntity: true,
      );
    }
    takeFirsts.stop();
    final rebase = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      await db.rebaseOutboxOps(
        kind: _kind,
        entityId: 'entity-${i * 2}',
        serverVersion: DateTime.utc(2026, 1, 2),
      );
    }
    rebase.stop();

    // The plans of the statements the library really sent.
    final issued = {
      for (final statement in probe.statements)
        if (statement.sql.contains('sync_outbox'))
          statement.sql: statement.args,
    };
    final unindexed = <String>[];
    for (final MapEntry(key: statement, value: args) in issued.entries) {
      final plan = await queryPlanOf(db, statement, args);
      final scans = plan.any(
        (step) =>
            step.contains('TEMP B-TREE') ||
            (step.contains('sync_outbox') && !step.contains('INDEX')) ||
            // The operations of a row ahead of the one handed out (the
            // first of each row), read by the alias they go by there.
            step.startsWith('SCAN ahead'),
      );
      if (scans) unindexed.add('${statement.split(' WHERE ').first}: $plan');
    }

    String ms(Stopwatch watch) =>
        (watch.elapsedMicroseconds / runs / 1000).toStringAsFixed(2);
    final evidence =
        'Indexes after the first sync: '
        '${indexes.isEmpty ? 'none' : indexes.join(', ')}. With '
        '$probeQueuedOps operations queued (average of $runs runs): take 100 '
        'of one kind ${ms(take)} ms, take 100 of any kind ${ms(takeAll)} ms, '
        'take the first of 100 rows of one kind (as a push does) '
        '${ms(takeFirsts)} ms, re-base one entity ${ms(rebase)} ms. '
        '${issued.length} distinct outbox statement(s) checked, '
        '${unindexed.length} without an index.';

    if (indexes.length == _outboxIndexes.length && unindexed.isEmpty) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The queue is scanned (and sorted) for every batch and for every '
      'pushed operation, so draining N operations costs N². $evidence '
      '${unindexed.join(' | ')}',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

Future<List<String>> _indexesOf(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'index' "
        "AND tbl_name = 'sync_outbox' AND name LIKE 'idx_%' ORDER BY name",
      )
      .get();
  return [for (final row in rows) row.read<String>('name')];
}

// ---------------------------------------------------------------------------
// P3
// ---------------------------------------------------------------------------

/// P3: a pushed batch is marked as being sent in one transaction and written
/// back in another — two commits, not one per statement.
Future<ScenarioOutcome> batchIsCommittedOnce(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 200, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  try {
    await _wipe(db);
    // The first sync of a database is a full resync; get it out of the way.
    await engine.sync();
    await _queueNew(db, probeBatchOps, title: 'Batch');

    probe.reset();
    final stopwatch = Stopwatch()..start();
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    stopwatch.stop();

    final commits = probe.commits;
    final evidence =
        'Pushed ${stats.pushed} operations in one batch in '
        '${stopwatch.elapsedMilliseconds} ms. Local commits while doing so: '
        '$commits (${probe.transactions} transaction(s) that wrote, '
        '${probe.writesOutsideTransaction} write(s) committed on their own; '
        '${probe.readOnlyTransactions} transaction(s) that only read, which '
        'commit nothing); operations left in the outbox: '
        '${(await db.takeOutbox()).length}.';

    if (stats.pushed == probeBatchOps && commits <= 2) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Every server row, the acknowledgement and every re-base was '
      'committed separately: slow on disk, and a crash in between leaves '
      'rows written back whose operations are still queued. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P4
// ---------------------------------------------------------------------------

/// P4: every page of a pull is one transaction — its rows and the cursor
/// that moves past them — and a table watch hears of each page once.
Future<ScenarioOutcome> pullPageIsOneTransaction(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engineOn(
    db,
    _transport(ctx, client),
    config: const SyncConfig(pageSize: probePullPageSize),
  );
  final seen = <int>[];
  StreamSubscription<List<Todo>>? watch;

  try {
    await _wipe(db);
    await engine.sync();
    await _putOnServer(ctx, probePullRows, title: 'Pulled row');

    watch = db.select(db.todos).watch().listen((rows) => seen.add(rows.length));
    await _until(() => seen.isNotEmpty);
    await _settled(() => seen.length);
    final before = seen.length;

    probe.reset();
    final from = client.requests.length;
    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    await _until(() => seen.isNotEmpty && seen.last == probePullRows);
    await _settled(() => seen.length);

    const pages = probePullPages;
    final lists = _lists(client, from);
    final together = [
      for (final writes in probe.writeTransactions)
        writes.any(_writesTodos) && writes.any(_writesCursor),
    ];
    final emissions = seen.length - before;
    final evidence =
        '$probePullRows server rows, pageSize $probePullPageSize: $lists '
        'list request(s), ${stats.pulled} row(s) stored. Commits: '
        '${probe.transactions} transaction(s) that wrote — rows and cursor '
        'together in ${together.where((t) => t).length} — and '
        '${probe.writesOutsideTransaction} write(s) outside any'
        '${_outside(probe)}. The todos watch emitted $emissions time(s) '
        '(row counts ${seen.skip(before).join(', ')}).';

    if (lists == pages &&
        stats.pulled == probePullRows &&
        probe.transactions == pages &&
        together.every((t) => t) &&
        probe.writesOutsideTransaction == 0 &&
        emissions >= 1 &&
        emissions <= pages) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A page is not stored as one commit: its rows and the cursor that '
      'moves past them are committed apart (or a page takes more than one '
      'transaction), so every page costs more commits than one and a crash '
      'in between leaves the two out of step. $evidence',
    );
  } finally {
    await watch?.cancel();
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P5
// ---------------------------------------------------------------------------

/// P5: edits of one row before a push fold into one operation and one
/// request; a writer made with `coalesce: false` keeps one of each per edit.
Future<ScenarioOutcome> editsOfOneRowCoalesce(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engine(ctx, client);
  final batches = <PushBatchProcessedEvent>[];
  final subscription = engine.events.listen((event) {
    if (event is PushBatchProcessedEvent) batches.add(event);
  });

  Future<_EditsPushed> editAndPush(
    SyncWriter<AppDatabase> writer,
    String title,
  ) async {
    final synced = await _createAndSync(ctx, engine, title: title);
    for (var i = 1; i <= probeEdits; i++) {
      await writer
          .forTable(todoSyncTable(ctx.db))
          .replaceAndEnqueue(
            synced.copyWith(
              title: 'Edit $i of $probeEdits',
              updatedAt: DateTime.now().toUtc(),
            ),
            baseUpdatedAt: synced.updatedAt,
            changedFields: {'title'},
          );
    }
    final queued = [
      for (final op in await ctx.db.takeOutbox(limit: 100))
        if (op.id == synced.id) op,
    ];
    final path = '/$_kind/${synced.id}';
    final putsBefore = client.count('PUT', path);
    batches.clear();
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await _eventsDelivered();
    return (
      queued: queued.length,
      carried: switch (queued.lastOrNull) {
        final UpsertOp op => '${op.payloadJson['title']}',
        _ => '-',
      },
      puts: client.count('PUT', path) - putsBefore,
      batches: batches.length,
      server: '${(await _serverTodo(ctx, synced.id))['title']}',
      conflicts: stats.conflicts,
    );
  }

  try {
    await engine.sync();
    final folded = await editAndPush(SyncWriter<AppDatabase>(ctx.db), 'Folded');
    final apart = await editAndPush(
      SyncWriter<AppDatabase>(ctx.db, coalesce: false),
      'One operation per edit',
    );
    const last = 'Edit $probeEdits of $probeEdits';
    final evidence =
        '$probeEdits edits of one row. Coalescing: ${folded.queued} op(s) '
        'queued carrying "${folded.carried}", pushed as ${folded.puts} PUT(s) '
        'in ${folded.batches} batch(es). coalesce: false: ${apart.queued} '
        'op(s), ${apart.puts} PUT(s) in ${apart.batches} batch(es) — one op '
        'of a row per batch, each re-based on the last. Conflicts '
        '${folded.conflicts + apart.conflicts}; the server holds '
        '"${folded.server}" and "${apart.server}".';

    if (folded.queued == 1 &&
        folded.carried == last &&
        folded.puts == 1 &&
        apart.queued == probeEdits &&
        apart.puts == probeEdits &&
        folded.conflicts + apart.conflicts == 0 &&
        folded.server == last &&
        apart.server == last) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Edits of one row are not folded into one request, or the writer that '
      'must not fold them did, or the last edit is not the one that '
      'arrived. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

typedef _EditsPushed = ({
  int queued,
  String carried,
  int puts,
  int batches,
  String server,
  int conflicts,
});

// ---------------------------------------------------------------------------
// P6
// ---------------------------------------------------------------------------

/// P6: writes within the debounce are pushed by one run the engine starts
/// itself (`SyncTrigger.enqueue`), also a write made inside the caller's own
/// transaction.
Future<ScenarioOutcome> writesPushThemselves(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engine(
    ctx,
    client,
    config: const SyncConfig(
      pushOnEnqueue: true,
      enqueuePushDebounce: probeDebounce,
    ),
  );
  final runs = <(SyncRunStarted, DateTime)>[];
  final completed = <SyncCompleted>[];
  final batches = <PushBatchProcessedEvent>[];
  final subscription = engine.events.listen((event) {
    switch (event) {
      case SyncRunStarted():
        runs.add((event, DateTime.now()));
      case SyncCompleted():
        completed.add(event);
      case PushBatchProcessedEvent():
        batches.add(event);
      default:
    }
  });
  bool pushed() => completed.any((run) => run.trigger == SyncTrigger.enqueue);

  try {
    await engine.sync();
    runs.clear();
    completed.clear();
    batches.clear();

    // 1. Five writes, one after the other.
    final writes = Stopwatch()..start();
    final ids = await _queueNew(ctx.db, 5, title: 'Pushed by itself');
    writes.stop();
    final lastWrite = DateTime.now();
    final burstPushed = await _until(pushed);
    final burstRuns = [
      for (final (run, at) in runs)
        (run.trigger, at.difference(lastWrite).inMilliseconds),
    ];
    final burstBatches = [for (final batch in batches) batch.batchSize];
    final burstPuts = [
      for (final id in ids) client.count('PUT', '/$_kind/$id'),
    ];

    // 2. A write inside the caller's own transaction.
    runs.clear();
    completed.clear();
    batches.clear();
    late final List<String> inner;
    await ctx.db.transaction(() async {
      inner = await _queueNew(ctx.db, 1, title: 'Written in a transaction');
    });
    final innerPushed = await _until(pushed);
    final innerRuns = [for (final (run, _) in runs) run.trigger];
    final innerPuts = client.count('PUT', '/$_kind/${inner.single}');
    final queued = (await ctx.db.takeOutbox()).length;

    final evidence =
        '5 writes in ${writes.elapsedMilliseconds} ms → run(s) '
        '${burstRuns.map((r) => '${r.$1.name} after ${r.$2} ms').join(', ')} '
        '(debounce ${probeDebounce.inMilliseconds} ms), push batch sizes '
        '$burstBatches, PUTs per row $burstPuts. A write inside the caller\'s '
        'transaction → run(s) ${innerRuns.map((t) => t.name).join(', ')}, '
        '$innerPuts PUT; $queued op(s) left queued.';

    if (burstPushed &&
        burstRuns.length == 1 &&
        burstRuns.single.$1 == SyncTrigger.enqueue &&
        burstRuns.single.$2 >= probeDebounce.inMilliseconds &&
        burstBatches.length == 1 &&
        burstBatches.single == 5 &&
        burstPuts.every((puts) => puts == 1) &&
        innerPushed &&
        innerRuns.length == 1 &&
        innerPuts == 1 &&
        queued == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The writes did not push themselves as one run after the debounce — '
      'or the write made inside the caller\'s transaction never went out. '
      '$evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P7
// ---------------------------------------------------------------------------

/// P7: an edit made while the push of the row's operation is on its way is
/// an operation of its own — not folded into the one that was sent, not
/// acknowledged with it — the next batch sends it, and the row shows it all
/// along: the write-back of the batch before does not put the older version
/// over it.
Future<ScenarioOutcome> editDuringPushIsKept(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  String? watched;
  final batches = <({List<String> ops, String? row})>[];
  final transport = _CountingTransport(
    _transport(ctx, client),
    onPush: (ops) async {
      final id = watched;
      if (id == null) return;
      batches.add((
        ops: [
          for (final op in ops)
            if (op.id == id) '${_titleOf(op)}',
        ],
        // What the app shows while this batch is being sent: the batch
        // before has been written back by now.
        row: (await _todoIn(ctx.db, id))?.title,
      ));
    },
  );
  final engine = _engineOn(ctx.db, transport);
  const sent = 'Sent while the server is slow';
  const during = 'Edited while it was on its way';

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Before the push');
    final id = watched = synced.id;
    await _editLikeTheApp(ctx.db, id, title: sent);

    final path = '/$_kind/$id';
    await _simulate(ctx, 'delay', {'milliseconds': 1200, 'requests': 1});
    final putsBefore = client.count('PUT', path);
    batches.clear();
    final push = engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final inFlight = await _until(() => client.count('PUT', path) > putsBefore);
    await _editLikeTheApp(ctx.db, id, title: during);
    final queuedDuring = await _queuedOf(ctx.db, id);
    final stats = await push;

    final queuedEnd = await _queuedOf(ctx.db, id);
    final server = (await _serverTodo(ctx, id))['title'];
    final rowEnd = (await _todoIn(ctx.db, id))?.title;
    final puts = client.count('PUT', path) - putsBefore;
    final between = batches.length > 1 ? batches[1].row : null;

    final distinct = {for (final op in queuedDuring) op.opId}.length;
    final evidence =
        'PUT in flight: $inFlight; the row then had ${queuedDuring.length} '
        'op(s) queued, $distinct distinct (the edit was '
        '${distinct == queuedDuring.length && distinct > 1 ? 'not ' : ''}'
        'folded into the one on its way). The push sent ${batches.length} '
        'batch(es): '
        '${batches.map((b) => b.ops.map((t) => '"$t"').join(', ')).join(' then ')}; '
        'while the second was on its way the row showed "$between". Pushed '
        '${stats.pushed}, $puts PUT(s), ${queuedEnd.length} op(s) left; the '
        'server has "$server", the row "$rowEnd".';

    if (inFlight &&
        queuedDuring.length == 2 &&
        batches.length == 2 &&
        _listEquals(batches[0].ops, [sent]) &&
        _listEquals(batches[1].ops, [during]) &&
        between == during &&
        puts == 2 &&
        queuedEnd.isEmpty &&
        server == during &&
        rowEnd == during) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The edit made while the push was on its way did not stay the one the '
      'app shows: ${between == sent ? 'the write-back of the batch before '
                'put the older version into the row while the newer edit '
                'waited in the outbox, so the screen went back to it for a '
                'round trip' : 'it was folded into the operation already '
                'sent, acknowledged with it, or never sent'}. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

String? _titleOf(Op op) => switch (op) {
  UpsertOp(:final payloadJson) => payloadJson['title'] as String?,
  DeleteOp() => 'DELETE',
};

// ---------------------------------------------------------------------------
// P8
// ---------------------------------------------------------------------------

/// P8: an operation the server turns down costs one attempt per sync and is
/// left alone after `maxOutboxTryCount`; one it cannot deliver for want of a
/// server is retried by the engine on the backoff, never before its time,
/// at no cost — both on the scenario's clock (`SyncConfig.clock`).
Future<ScenarioOutcome> retriesFollowTheSchedule(ScenarioContext ctx) async {
  final clock = _Clock(DateTime.utc(2031, 1, 1, 9));
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  const budget = 5;
  final rejecting = _engine(
    ctx,
    client,
    config: SyncConfig(clock: clock.now, maxOutboxTryCount: budget),
  );
  SyncEngine<AppDatabase>? retrying;

  try {
    // 1. Turned down (422) every time.
    final rejected = (await _queueNew(ctx.db, 1, title: 'Refused')).single;
    final rejectedPath = '/$_kind/$rejected';
    await _simulate(ctx, 'fail_writes', {
      'status': 422,
      'requests': 100,
      'id': rejected,
    });
    final putsPerSync = <int>[];
    final tries = <int>[];
    DateTime? lastTriedAt;
    DateTime? clockAtLastAttempt;
    for (var i = 0; i < budget + 2; i++) {
      clock.advance(const Duration(minutes: 1));
      final before = client.count('PUT', rejectedPath);
      await rejecting.sync(pushKinds: {_kind}, pullKinds: const {});
      final puts = client.count('PUT', rejectedPath) - before;
      putsPerSync.add(puts);
      final entry = (await rejecting.getOutboxEntries(ids: {rejected})).single;
      tries.add(entry.tryCount);
      if (puts > 0) {
        lastTriedAt = entry.lastTriedAt;
        clockAtLastAttempt = clock.now();
      }
    }
    await _simulate(ctx, 'fail_writes', {'status': 422, 'requests': 0});
    final stuck = [
      for (final op in await rejecting.getStuckOperations()) op.id,
    ];

    // 2. No server (503) three times, with pushOnEnqueue.
    retrying = _engine(
      ctx,
      client,
      config: SyncConfig(
        clock: clock.now,
        maxOutboxTryCount: budget,
        pushOnEnqueue: true,
        enqueuePushDebounce: const Duration(milliseconds: 50),
        backoffMin: probeBackoff.first,
        backoffMultiplier: probeBackoff.factor,
        backoffMax: probeBackoff.cap,
      ),
    );
    final completed = <SyncCompleted>[];
    final subscription = retrying.events.listen((event) {
      if (event is SyncCompleted) completed.add(event);
    });
    final unreachable = 'scenario-${_uuid.v4()}';
    final unreachablePath = '/$_kind/$unreachable';
    final scheduled = <DateTime>[];
    final unreachableTries = <int>{};
    final entries = retrying.watchOutboxEntries(ids: {unreachable}).listen((
      entries,
    ) {
      for (final entry in entries) {
        unreachableTries.add(entry.tryCount);
        final at = entry.nextAttemptAt;
        if (at != null && (scheduled.isEmpty || scheduled.last != at)) {
          scheduled.add(at);
        }
      }
    });
    await _simulate(ctx, 'fail_writes', {
      'status': 503,
      'requests': 3,
      'id': unreachable,
    });
    final now = DateTime.now().toUtc();
    await _writer(ctx.db).insertAndEnqueue(
      Todo(id: unreachable, title: 'Waits for the server', updatedAt: now),
      localTimestamp: now,
    );
    final delivered = await _until(
      () => completed.any((run) => (run.stats?.pushed ?? 0) > 0),
      timeout: const Duration(seconds: 8),
    );
    final putsAtDelivery = client.count('PUT', unreachablePath);
    await Future<void>.delayed(const Duration(seconds: 1));
    final putsAfterQuiet = client.count('PUT', unreachablePath);
    await entries.cancel();
    await subscription.cancel();

    final sentAt = [
      for (var i = 0; i < client.requests.length; i++)
        if (client.requests[i].method == 'PUT' &&
            client.requests[i].url.path.endsWith(unreachablePath))
          client.sentAt[i],
    ];
    final gaps = [
      for (var i = 1; i < sentAt.length; i++)
        (sentAt[i] - sentAt[i - 1]).inMilliseconds,
    ];
    final schedule = [
      for (var i = 0; i < 3; i++)
        _backoff(
          i + 1,
          probeBackoff.first,
          probeBackoff.factor,
          probeBackoff.cap,
        ).inMilliseconds,
    ];
    final expectedAt = [
      for (final ms in schedule) clock.now().add(Duration(milliseconds: ms)),
    ];
    final retriedOnTime =
        gaps.length == schedule.length &&
        [for (var i = 0; i < gaps.length; i++) gaps[i] >= schedule[i]]
            .every((onTime) => onTime);

    final evidence =
        'Refused (422), ${budget + 2} syncs: PUTs per sync $putsPerSync, '
        'tryCount $tries, stuck ${stuck.length} (the refused one: '
        '${stuck.contains(rejected)}), lastTriedAt ${lastTriedAt?.toIso8601String()} (scenario clock '
        '${clockAtLastAttempt?.toIso8601String()}). No server (503 ×3) with '
        'pushOnEnqueue: PUTs ${sentAt.length} (delivered: $delivered), gaps '
        '$gaps ms against the schedule $schedule ms; nextAttemptAt '
        '${scheduled.map((at) => '+${at.difference(clock.now()).inMilliseconds} ms').join(', ')} '
        'on the scenario clock; tryCount ${unreachableTries.toList()}; '
        '${putsAfterQuiet - putsAtDelivery} PUT(s) in the second after it '
        'went through.';

    if (_listEquals(putsPerSync, [1, 1, 1, 1, 1, 0, 0]) &&
        _listEquals(tries, [1, 2, 3, 4, 5, 5, 5]) &&
        stuck.length == 1 &&
        stuck.single == rejected &&
        lastTriedAt != null &&
        lastTriedAt.isAtSameMomentAs(clockAtLastAttempt!) &&
        delivered &&
        sentAt.length == 4 &&
        retriedOnTime &&
        _listEquals(scheduled, expectedAt) &&
        unreachableTries.every((count) => count == 0) &&
        putsAfterQuiet == putsAtDelivery) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The retries do not keep to their schedule: an attempt came before '
      'its time or after the budget, a failure the operation is not to '
      'blame for was counted against it, or the times do not come from the '
      'engine\'s clock. $evidence',
    );
  } finally {
    rejecting.dispose();
    retrying?.dispose();
    client.close();
  }
}

/// The delay of the [attempt]th retry in a row: [first], times [factor] for
/// every retry before it, up to [cap] — what the engine schedules.
Duration _backoff(int attempt, Duration first, double factor, Duration cap) {
  var delay = first;
  for (var i = 1; i < attempt && delay < cap; i++) {
    delay *= factor;
  }
  return delay > cap ? cap : delay;
}

/// A clock the scenario moves: what `SyncConfig.clock` reads.
final class _Clock {
  new(this._now);

  DateTime _now;

  DateTime now() => _now;

  void advance(Duration by) => _now = _now.add(by);
}

// ---------------------------------------------------------------------------
// P9
// ---------------------------------------------------------------------------

/// P9: an expired token costs one renewal and one more request, not an
/// attempt of any operation; when the renewal fails, the sync fails as a
/// `SyncException` and the queue stays as it was.
Future<ScenarioOutcome> expiredTokenIsRenewedOnce(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final auth = AuthClient(
    backendUrl: Uri.parse(ctx.backendUrl),
    client: ctx.client,
  );
  final issued = <String>[];
  final expired = 'Bearer expired-${_uuid.v4()}';
  var renewals = 0;
  var failedRenewals = 0;
  final warm = _engine(ctx, client);
  final renewing = _engineOn(
    ctx.db,
    _transport(
      ctx,
      client,
      token: () async => expired,
      refreshToken: () async {
        renewals++;
        final token = await auth.login(ctx.user);
        issued.add(token);
        return 'Bearer $token';
      },
    ),
  );
  final refused = _engineOn(
    ctx.db,
    _transport(
      ctx,
      client,
      token: () async => expired,
      refreshToken: () async {
        failedRenewals++;
        throw StateError('the sign-in was refused');
      },
    ),
  );
  List<String> answersFrom(int from) => [
    for (final answer in client.responses.skip(from))
      '${answer.method} ${answer.status}',
  ];

  try {
    await warm.sync();

    // 1. The token expired; the renewal works.
    final renewed = await _queueNew(ctx.db, 3, title: 'Sent after a renewal');
    final from = client.responses.length;
    final stats = await renewing.sync(pushKinds: {_kind}, pullKinds: const {});
    final answers = answersFrom(from);
    final left = (await ctx.db.takeOutbox()).where(
      (op) => renewed.contains(op.id),
    );

    // 2. The token expired; the renewal fails.
    final waiting = await _queueNew(ctx.db, 3, title: 'Waits for a sign-in');
    final from2 = client.responses.length;
    Object? thrown;
    try {
      await refused.sync();
    } catch (error) {
      thrown = error;
    }
    final answers2 = answersFrom(from2);
    final kept = await refused.getOutboxEntries(ids: waiting.toSet());
    final category = thrown == null
        ? null
        : SyncErrorInfo.fromError(
            thrown is SyncOperationException ? thrown.cause ?? thrown : thrown,
          ).category;

    final evidence =
        'Expired token, renewal works: $renewals renewal(s), answers '
        '${answers.join(', ')}; pushed ${stats.pushed}, errors ${stats.errors}, '
        '${left.length} op(s) left. Renewal refused: $failedRenewals renewal '
        'attempt(s), answers ${answers2.join(', ')}; sync() '
        '${thrown == null ? 'returned' : 'threw ${_nameOf(thrown)} (${category?.name})'}; '
        '${kept.length} of ${waiting.length} op(s) still queued, tryCount '
        '${kept.map((entry) => entry.tryCount).toList()}.';

    if (renewals == 1 &&
        _listEquals(answers, ['PUT 401', 'PUT 200', 'PUT 200', 'PUT 200']) &&
        stats.pushed == 3 &&
        stats.errors == 0 &&
        left.isEmpty &&
        thrown is SyncException &&
        category == SyncErrorCategory.auth &&
        kept.length == waiting.length &&
        kept.every((entry) => entry.tryCount == 0)) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'An expired token was not renewed exactly once — or its failures were '
      'counted against the operations, or a sync that could not renew it '
      'did not say so. $evidence',
    );
  } finally {
    warm.dispose();
    renewing.dispose();
    refused.dispose();
    for (final token in issued) {
      try {
        await auth.logout(token);
      } on Object {
        // Gone with the server's memory.
      }
    }
    auth.close();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P10
// ---------------------------------------------------------------------------

/// P10: a server that checks versions with HTTP preconditions answers a
/// stale write `412` (with `If-Match`) or `428` (without): each is a
/// conflict, resolved by the table's strategy — one PUT and one resolution
/// PUT — never an error, never a loop.
Future<ScenarioOutcome> preconditionFailuresAreConflicts(
  ScenarioContext ctx,
) async {
  final server = _PreconditionServer(ctx.client);
  // Bounds the damage if the push loop spins: the 31st request fails locally.
  final client = RecordingClient(maxRequests: 30, inner: server);
  // The table's strategy is clientWins; the global one, serverWins, would
  // send no second PUT and keep the server's title.
  SyncEngine<AppDatabase> engineWith({required bool ifMatch}) => _engineOn(
    ctx.db,
    _transport(ctx, client, sendIfMatch: ifMatch),
    config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
    tableConflictConfigs: const {
      _kind: TableConflictConfig(strategy: ConflictStrategy.clientWins),
    },
  );
  final withIfMatch = engineWith(ifMatch: true);
  final withoutIfMatch = engineWith(ifMatch: false);

  Future<_Precondition> staleWrite(
    SyncEngine<AppDatabase> engine,
    String title,
  ) async {
    final synced = await _createAndSync(ctx, engine, title: 'Before $title');
    await _prioritizeOnServer(ctx, synced.id, priority: 1);
    await _editLikeTheApp(ctx.db, synced.id, title: title, base: synced);
    final from = client.requests.length;
    final answersFrom = client.responses.length;
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final puts = [
      for (final request in client.requests.skip(from))
        if (request.method == 'PUT') request,
    ];
    final onServer = await _serverTodo(ctx, synced.id);
    return (
      answers: [
        for (final answer in client.responses.skip(answersFrom))
          '${answer.method} ${answer.status}',
      ],
      ifMatch: puts.isEmpty ? null : puts.first.headers['If-Match'],
      forced: puts.where((r) => r.headers['X-Force-Update'] == 'true').length,
      forcedIfMatch: puts
          .where((r) => r.headers['X-Force-Update'] == 'true')
          .map((r) => r.headers['If-Match'])
          .firstOrNull,
      stats: stats,
      serverTitle: '${onServer['title']}',
      serverPriority: onServer['priority'],
      queued: (await _queuedOf(ctx.db, synced.id)).length,
    );
  }

  try {
    await withIfMatch.sync();
    final a = await staleWrite(withIfMatch, 'Edited here, sent with If-Match');
    final b = await staleWrite(withoutIfMatch, 'Edited here, no If-Match');

    String describe(_Precondition p) =>
        '${p.answers.join(', ')} (If-Match ${p.ifMatch ?? 'none'}, the '
        'forced PUT carried ${p.forcedIfMatch ?? 'none'}); conflicts '
        '${p.stats.conflicts}, resolved ${p.stats.conflictsResolved}, errors '
        '${p.stats.errors}; the server has "${p.serverTitle}", priority '
        '${p.serverPriority}; ${p.queued} op(s) left';
    final evidence =
        '412: ${describe(a)}. 428: ${describe(b)}. Requests '
        '${client.requests.length}, guard tripped: ${client.guardTripped}.';

    bool resolvedOnce(_Precondition p, int status, String title) =>
        _listEquals(p.answers, ['PUT $status', 'PUT 200']) &&
        p.forced == 1 &&
        p.forcedIfMatch == null &&
        p.stats.conflicts == 1 &&
        p.stats.conflictsResolved == 1 &&
        p.stats.errors == 0 &&
        p.serverTitle == title &&
        p.queued == 0;

    if (resolvedOnce(a, 412, 'Edited here, sent with If-Match') &&
        a.ifMatch != null &&
        resolvedOnce(b, 428, 'Edited here, no If-Match') &&
        b.ifMatch == null &&
        !client.guardTripped) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A precondition failure was not handled as the conflict it is — an '
      'error instead, the global strategy instead of the table\'s, or more '
      'requests than one PUT and one resolution. $evidence',
    );
  } finally {
    withIfMatch.dispose();
    withoutIfMatch.dispose();
    client.close();
    server.close();
  }
}

typedef _Precondition = ({
  List<String> answers,
  String? ifMatch,
  int forced,
  String? forcedIfMatch,
  SyncStats stats,
  String serverTitle,
  Object? serverPriority,
  int queued,
});

/// A server that checks versions with HTTP preconditions, in front of the
/// demo's backend: the backend answers a stale write `409` with its record,
/// and this answers it `412 Precondition Failed` when the write carried
/// `If-Match`, `428 Precondition Required` when it carried none — with the
/// same body.
final class _PreconditionServer extends http.BaseClient {
  /// [inner] is the scenario's client; `null` for one of this server's own.
  new(this._inner);

  final http.Client? _inner;
  late final http.Client _client = _inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _client.send(request);
    if (response.statusCode != 409) return response;
    return http.StreamedResponse(
      response.stream,
      request.headers.containsKey('If-Match') ? 412 : 428,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
    );
  }

  @override
  void close() {
    if (_inner == null) _client.close();
  }
}

// ---------------------------------------------------------------------------
// P11
// ---------------------------------------------------------------------------

/// P11: a full resync asks for each page once, stores each row once, and
/// commits each page as one transaction — its rows and the kind's cursor,
/// so that an interrupted resync resumes (K1-14) — with its own
/// bookkeeping in transactions too: the last-full-resync time is written
/// once, at the end.
Future<ScenarioOutcome> fullResyncPagesOnce(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engineOn(
    db,
    _transport(ctx, client),
    config: const SyncConfig(pageSize: probeResyncPageSize),
  );
  final events = <SyncEvent>[];
  final subscription = engine.events.listen(events.add);

  try {
    await _wipe(db);
    await _putOnServer(ctx, probeResyncRows, title: 'Resynced row');
    // A push-only sync creates the engine's indexes and pulls nothing.
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});

    events.clear();
    probe.reset();
    final from = client.requests.length;
    final result = await engine.fullResyncRun();
    await _eventsDelivered();

    const pages = probeResyncPages;
    final lists = _lists(client, from);
    final rows = await db.select(db.todos).get();
    final distinct = {for (final row in rows) row.id}.length;
    final started = events.whereType<SyncRunStarted>().toList();
    final finished = events.whereType<SyncCompleted>().toList();
    final resyncs = events.whereType<FullResyncStarted>().length;
    final pageEvents = events.whereType<PullPageProcessedEvent>().length;
    final pageTransactions = [
      for (final writes in probe.writeTransactions)
        if (writes.any(_writesTodos)) writes.any(_writesCursor),
    ];
    final lastResyncWrites = probe.statements
        .where(
          (s) =>
              s.write &&
              s.sql.contains('sync_cursors') &&
              s.args.contains(CursorKinds.fullResync),
        )
        .length;
    final sameRun =
        started.length == 1 &&
        finished.length == 1 &&
        started.single.runId == finished.single.runId;

    final evidence =
        '$probeResyncRows server rows, pageSize $probeResyncPageSize: '
        '$lists list request(s), $pageEvents page(s), '
        '${result.pull.pulled} row(s) pulled, ${rows.length} stored '
        '($distinct distinct). FullResyncStarted ×$resyncs; run '
        '${started.map((r) => '#${r.runId}').join(', ')} started, '
        '${finished.map((r) => '#${r.runId}').join(', ')} completed. '
        'Commits: ${probe.transactions} transaction(s) that wrote — '
        '${pageTransactions.length} with rows, '
        '${pageTransactions.where((t) => t).length} of them with the cursor '
        '— and ${probe.writesOutsideTransaction} write(s) outside any'
        '${_outside(probe)}. The last-full-resync time was written '
        '$lastResyncWrites time(s).';

    if (lists == pages &&
        pageEvents == pages &&
        result.pull.pulled == probeResyncRows &&
        rows.length == probeResyncRows &&
        distinct == probeResyncRows &&
        resyncs == 1 &&
        sameRun &&
        pageTransactions.length == pages &&
        pageTransactions.every((withCursor) => withCursor) &&
        probe.writesOutsideTransaction == 0 &&
        lastResyncWrites == 1) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The full resync asked for a page twice, stored a row twice, or '
      'committed its pages or its bookkeeping piece by piece. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P12
// ---------------------------------------------------------------------------

/// P12: a delete made here is one DELETE, and the app shows the row neither
/// before the push nor after it — also when the row was created (or edited)
/// before the push and its upsert goes first, in the push-only sync that
/// `pushOnEnqueue` runs; a delete made on another device arrives as a
/// tombstone that takes the row away inside the page's transaction.
Future<ScenarioOutcome> deletesTravelBothWays(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  /// Deletes [todo] the way the app's repository does: the row marked, a
  /// delete queued with the version it was.
  Future<void> deleteLikeTheApp(Todo todo) async {
    final now = DateTime.now().toUtc();
    await _writerOn(db).writeAndEnqueueDelete(
      localWrite: () => db
          .update(db.todos)
          .replace(
            todo
                .copyWith(deletedAtLocal: Value(now), updatedAt: now)
                .toInsertable(),
          ),
      id: todo.id,
      baseUpdatedAt: todo.updatedAt,
      localTimestamp: now,
    );
  }

  try {
    await _wipe(db);
    await engine.sync();

    // 1. A synced row, deleted here.
    final mine = await _createAndSyncOn(db, engine, title: 'Deleted here');
    await deleteLikeTheApp(mine);
    final shownBefore = await _shown(db, mine.id);
    final deletesBefore = client.count('DELETE', '/$_kind/${mine.id}');
    await engine.sync();
    final deletes =
        client.count('DELETE', '/$_kind/${mine.id}') - deletesBefore;
    final shownAfter = await _shown(db, mine.id);
    final onServer = await ctx.get(
      Uri.parse('${ctx.backendUrl}/$_kind/${mine.id}'),
      headers: ctx.authorization,
    );

    // 2. Created and deleted before any push; the push-only sync that a
    //    write sets off with pushOnEnqueue.
    final brief = (await _queueNew(
      db,
      1,
      title: 'Created, then deleted',
    )).single;
    await deleteLikeTheApp((await _todoIn(db, brief))!);
    final briefOps = [for (final op in await _queuedOf(db, brief)) op.title];
    final briefShownBefore = await _shown(db, brief);
    final briefFrom = client.requests.length;
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final briefRequests = [
      for (final request in client.requests.skip(briefFrom))
        if (request.url.path.endsWith('/$_kind/$brief')) request.method,
    ];
    final briefShownAfterPush = await _shown(db, brief);
    await engine.sync();
    final briefShownAfterPull = await _shown(db, brief);

    // 3. Deleted on another device.
    final theirs = await _createAndSyncOn(db, engine, title: 'Deleted there');
    final deleted = await ctx.delete(
      Uri.parse('${ctx.backendUrl}/$_kind/${theirs.id}'),
      headers: ctx.authorization,
    );
    probe.reset();
    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    final tombstone = await _todoIn(db, theirs.id);
    final shownTheirs = await _shown(db, theirs.id);
    final inPage = probe.writeTransactions.where(
      (writes) => writes.any(_writesTodos),
    );
    final todosOutside = probe.writesOutside.where(_writesTodos).length;

    final evidence =
        'Synced, deleted here: shown before the push $shownBefore, '
        '$deletes DELETE, shown after the sync $shownAfter, the server '
        'answers ${onServer.statusCode}. Created and deleted before a push '
        '(ops ${briefOps.map((t) => t == 'DELETE' ? t : 'PUT').join(', ')}): '
        'shown before $briefShownBefore, the push-only sync sent '
        '${briefRequests.join(', ')}, shown after it '
        '$briefShownAfterPush, after the next pull $briefShownAfterPull. '
        'Deleted there (${deleted.statusCode}): the pull brought '
        '${stats.pulled} row(s); deletedAt '
        '${tombstone?.deletedAt?.toIso8601String()}, shown $shownTheirs; '
        'written in ${inPage.length} transaction(s), $todosOutside row '
        'write(s) outside one.';

    if (!shownBefore &&
        deletes == 1 &&
        !shownAfter &&
        onServer.statusCode == 404 &&
        !briefShownBefore &&
        _listEquals(briefRequests, ['PUT', 'DELETE']) &&
        !briefShownAfterPush &&
        !briefShownAfterPull &&
        tombstone?.deletedAt != null &&
        !shownTheirs &&
        inPage.length == 1 &&
        todosOutside == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      '${briefShownAfterPush ? 'A row deleted here came back: the push wrote '
                'the server\'s answer to the upsert queued before the delete '
                'over the deleted row, and the DELETE writes nothing back — '
                'the app shows it again until a pull brings the tombstone. ' : ''}'
      'A delete did not travel as one. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P13
// ---------------------------------------------------------------------------

/// P13: a whole `sync()` — push, pull, cursor — writes only inside
/// transactions.
Future<ScenarioOutcome> syncWritesOnlyInTransactions(
  ScenarioContext ctx,
) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  try {
    await _wipe(db);
    await engine.sync();
    await _putOnServer(ctx, 3, title: 'From another device');
    await _queueNew(db, 3, title: 'From this device');

    probe.reset();
    final stats = await engine.sync();
    final evidence =
        'One sync(): pushed ${stats.pushed}, pulled ${stats.pulled}; '
        '${probe.statements.length} statements, ${probe.transactions} '
        'transaction(s) that wrote, ${probe.writesOutsideTransaction} '
        'write(s) outside any${_outside(probe)}.';

    if (stats.pushed == 3 &&
        stats.pulled >= 3 &&
        probe.writesOutsideTransaction == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A sync writes outside a transaction: each such write is a commit of '
      'its own, and nothing ties it to the writes it belongs with. '
      '$evidence',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P14
// ---------------------------------------------------------------------------

/// P14: every run is announced once and completed once under the same id —
/// one per kind of a `sync()`, one for a full resync — and the push and
/// conflict events agree with what was sent and counted.
Future<ScenarioOutcome> everyRunIsReportedOnce(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final transport = _CountingTransport(_transport(ctx, client));
  final engine = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: transport,
    tables: [todoSyncTable(ctx.db), noteSyncTable(ctx.db)],
  );
  final events = <SyncEvent>[];
  final subscription = engine.events.listen(events.add);

  ({int started, int completed, Set<int> ids, bool paired}) runsIn(
    List<SyncEvent> seen,
  ) {
    final started = [for (final e in seen.whereType<SyncRunStarted>()) e.runId];
    final completed = [
      for (final e in seen.whereType<SyncCompleted>()) e.runId,
    ];
    return (
      started: started.length,
      completed: completed.length,
      ids: started.toSet(),
      paired:
          started.toSet().length == started.length &&
          _listEquals([...started]..sort(), [...completed.nonNulls]..sort()),
    );
  }

  try {
    await engine.sync();
    await _eventsDelivered();
    final resync = runsIn(events);
    final resyncStarts = events.whereType<FullResyncStarted>().length;

    final conflicting = await _createAndSync(ctx, engine, title: 'Contested');
    await _prioritizeOnServer(ctx, conflicting.id, priority: 1);
    await _editLikeTheApp(
      ctx.db,
      conflicting.id,
      title: 'Edited on both sides',
      base: conflicting,
    );
    await _queueNew(ctx.db, 2, title: 'New todo');
    final now = DateTime.now().toUtc();
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(noteSyncTable(ctx.db))
        .insertAndEnqueue(
          Note(
            id: 'scenario-${_uuid.v4()}',
            title: 'New note',
            body: 'Pushed with the todos',
            updatedAt: now,
          ),
          localTimestamp: now,
        );

    events.clear();
    transport.reset();
    final stats = await engine.sync();
    await _eventsDelivered();
    final first = runsIn(events);
    final batches = events.whereType<PushBatchProcessedEvent>().toList();
    final batchConflicts = batches.fold(0, (sum, b) => sum + b.conflictCount);
    final batchSuccesses = batches.fold(0, (sum, b) => sum + b.successCount);
    final detected = events.whereType<ConflictDetectedEvent>().length;
    final resolved = events.whereType<ConflictResolvedEvent>().length;

    events.clear();
    await engine.sync();
    await _eventsDelivered();
    final second = runsIn(events);

    final evidence =
        'Full resync: $resyncStarts FullResyncStarted, ${resync.started} run '
        'started, ${resync.completed} completed. A sync() of 2 kinds: '
        '${first.started} runs started, ${first.completed} completed, ids '
        '${first.ids}, paired: ${first.paired}; ${batches.length} '
        'PushBatchProcessedEvent(s) for ${transport.pushes} push call(s) '
        '(${transport.pushedOps} ops), successes $batchSuccesses = pushed '
        '${stats.pushed}; conflicts: $batchConflicts in the batch events, '
        '$detected detected, $resolved resolved = counted ${stats.conflicts} / '
        '${stats.conflictsResolved}, ${transport.resolutions} resolution '
        'write(s), ${transport.forcePushes} forced push(es). '
        'The next sync(): runs ${second.ids}, paired: ${second.paired}.';

    if (resyncStarts == 1 &&
        resync.started == 1 &&
        resync.paired &&
        first.started == 2 &&
        first.paired &&
        batches.length == transport.pushes &&
        batchSuccesses == stats.pushed &&
        stats.pushed == 3 &&
        batchConflicts == stats.conflicts &&
        detected == stats.conflicts &&
        resolved == stats.conflictsResolved &&
        stats.conflicts == 1 &&
        second.started == 2 &&
        second.paired &&
        second.ids.intersection(first.ids).isEmpty) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The events do not tell the runs as they happened: a run started or '
      'completed twice or not at all, or the batch and conflict events '
      'disagree with what was sent and counted. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

/// A transport that counts what the engine asks of it — and lets a probe
/// look at the database as each batch goes out ([onPush]).
final class _CountingTransport implements TransportAdapter {
  new(this._inner, {this.onPush});

  final TransportAdapter _inner;

  /// Runs before a batch is handed on, once the batch before it has been
  /// written back.
  final Future<void> Function(List<Op> ops)? onPush;

  int pushes = 0;
  int pushedOps = 0;
  int forcePushes = 0;

  /// The writes of conflicts' resolutions: a push of its own, based on the
  /// version the conflict reported, under a key of its own
  /// (`{opId}:resolve:…`) — not one of the engine's batches.
  int resolutions = 0;

  void reset() {
    pushes = 0;
    pushedOps = 0;
    forcePushes = 0;
    resolutions = 0;
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) => _inner.pull(
    kind: kind,
    updatedSince: updatedSince,
    pageSize: pageSize,
    pageToken: pageToken,
    afterId: afterId,
    includeDeleted: includeDeleted,
  );

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    if (ops.isNotEmpty && ops.every((op) => op.opId.contains(':resolve:'))) {
      resolutions++;
      return _inner.push(ops);
    }
    pushes++;
    pushedOps += ops.length;
    await onPush?.call(ops);
    return _inner.push(ops);
  }

  @override
  Future<PushResult> forcePush(Op op) {
    forcePushes++;
    return _inner.forcePush(op);
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) =>
      _inner.fetch(kind: kind, id: id);

  @override
  Future<bool> health() => _inner.health();
}

// ---------------------------------------------------------------------------
// P15
// ---------------------------------------------------------------------------

/// P15: during a push of [probeBatchOps] operations, a watch of the table
/// and `watchOutboxEntries` hear of each transaction that wrote at most
/// once — not of every row.
Future<ScenarioOutcome> watchersFireOncePerCommit(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));
  final todos = <int>[];
  final outbox = <int>[];
  StreamSubscription<List<Todo>>? todoWatch;
  StreamSubscription<List<OutboxEntry>>? outboxWatch;

  try {
    await _wipe(db);
    await engine.sync();
    await _queueNew(db, probeBatchOps, title: 'Watched');

    todoWatch = db.select(db.todos).watch().listen((r) => todos.add(r.length));
    outboxWatch = engine.watchOutboxEntries().listen(
      (entries) => outbox.add(entries.length),
    );
    await _until(() => todos.isNotEmpty && outbox.isNotEmpty);
    await _settled(() => todos.length + outbox.length);
    final todosBefore = todos.length;
    final outboxBefore = outbox.length;

    probe.reset();
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await _until(() => outbox.isNotEmpty && outbox.last == 0);
    await _settled(() => todos.length + outbox.length);

    final todoEmissions = todos.length - todosBefore;
    final outboxEmissions = outbox.length - outboxBefore;
    final commits = probe.commits;
    final evidence =
        'A push of ${stats.pushed} operations committed $commits time(s) '
        '(${probe.transactions} transaction(s), '
        '${probe.writesOutsideTransaction} write(s) outside one). The todos '
        'watch emitted $todoEmissions time(s), watchOutboxEntries '
        '$outboxEmissions time(s) (entries ${outbox.skip(outboxBefore).join(' → ')}).';

    if (stats.pushed == probeBatchOps &&
        todoEmissions >= 1 &&
        todoEmissions <= commits &&
        outboxEmissions >= 1 &&
        outboxEmissions <= commits &&
        outbox.last == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'What the UI watches heard of the push more often than the push '
      'committed — once per row instead of once per transaction — so every '
      'screen that shows the list or the sync state rebuilds that often. '
      '$evidence',
    );
  } finally {
    await todoWatch?.cancel();
    await outboxWatch?.cancel();
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P16
// ---------------------------------------------------------------------------

/// P16: a `sync()` called while one is running joins it: the two calls cost
/// one run's requests and get one run's result.
Future<ScenarioOutcome> secondSyncJoinsTheFirst(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engine(ctx, client);
  final started = <int>[];
  final subscription = engine.events.listen((event) {
    if (event is SyncRunStarted) started.add(event.runId);
  });

  Future<({int requests, int runs})> alone() async {
    await _queueNew(ctx.db, 3, title: 'Pushed alone');
    await _simulate(ctx, 'delay', {'milliseconds': 600, 'requests': 1});
    final from = client.requests.length;
    final runsFrom = started.length;
    await engine.sync();
    return (
      requests: client.requests.length - from,
      runs: started.length - runsFrom,
    );
  }

  try {
    await engine.sync();

    await _queueNew(ctx.db, 3, title: 'Pushed by the first call');
    await _simulate(ctx, 'delay', {'milliseconds': 600, 'requests': 1});
    final from = client.requests.length;
    final runsFrom = started.length;
    final first = engine.sync();
    final underWay = await _until(() => client.requests.length > from);
    final second = engine.sync();
    final (a, b) = await (first, second).wait;
    final joined = (
      requests: client.requests.length - from,
      runs: started.length - runsFrom,
    );
    final control = await alone();

    final evidence =
        'Two sync() calls, the second while the first was under way '
        '($underWay): ${joined.runs} run(s), ${joined.requests} request(s); '
        'the same work alone: ${control.runs} run(s), ${control.requests} '
        'request(s). The second call got the first one\'s stats: '
        '${identical(a, b)} (pushed ${a.pushed}/${b.pushed}, pulled '
        '${a.pulled}/${b.pulled}).';

    if (underWay &&
        joined.runs == 1 &&
        control.runs == 1 &&
        joined.requests == control.requests &&
        identical(a, b) &&
        a.pushed == 3) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A sync() called during another one started a run of its own: the '
      'same operations were read twice and the server asked twice. '
      '$evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P17
// ---------------------------------------------------------------------------

/// P17: a push of [probeBatchOps] operations stays within one statement per
/// operation and [probeStatementSlack] more — a query per operation beyond
/// that is an N+1 that crept in.
Future<ScenarioOutcome> pushStaysWithinItsStatementBudget(
  ScenarioContext ctx,
) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 80, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  try {
    await _wipe(db);
    await engine.sync();
    await _queueNew(db, probeBatchOps, title: 'Counted');

    probe.reset();
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    const budget = probeBatchOps + probeStatementSlack;
    final count = probe.statements.length;
    final evidence =
        'A push of ${stats.pushed} operations ran $count statements (budget '
        '$budget): ${probe.statements.where((s) => !s.write).length} reads, '
        '${probe.statements.where((s) => s.write).length} writes, '
        '${probe.batchedStatements} of them batched. Most frequent: '
        '${probe.topStatements().join('; ')}.';

    if (stats.pushed == probeBatchOps && count <= budget) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The push runs more statements than its operations need — a query '
      'per operation somewhere, which grows with every queued write. '
      '$evidence',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P18
// ---------------------------------------------------------------------------

/// A word only every hundredth generated quotation has.
const _searchMarker = 'quillwort';

/// P18: a batch of [probeIndexedDocs] documents is written in one
/// transaction; a search is answered by the FTS index, not a scan; and over
/// [probeSearchRows] rows it takes less than [probeSearchBudget].
Future<ScenarioOutcome> searchIndexAndQueryPlan(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_searchProbeDatabase, interceptor: probe);
  final search = SearchEngine<AppDatabase>(
    db: db,
    config: appSearchConfig.copyWith(
      // The probe indexes by hand: no pass of the engine's own in between.
      indexDebounce: const Duration(minutes: 10),
      batchSize: probeIndexedDocs,
    ),
    tables: [db.quotes],
  );

  try {
    await db.delete(db.quotes).go();
    // The quotations have no user_id: they are indexed as shared, under ''.
    await search.clear(userId: '');
    await search.clear(userId: ctx.user);

    // 1. One batch.
    await _writeQuotes(db, from: 0, count: probeIndexedDocs);
    await search.start(userId: ctx.user);
    probe.reset();
    final firstPass = Stopwatch()..start();
    final first = await search.indexNow();
    firstPass.stop();
    final documentTransactions = [
      for (final writes in probe.writeTransactions)
        if (writes.any(_writesDocument)) writes.where(_writesDocument).length,
    ];
    final otherTransactions = probe.transactions - documentTransactions.length;
    final outside = probe.writesOutsideTransaction;

    // 2. Ten thousand rows.
    final writing = Stopwatch()..start();
    await _writeQuotes(
      db,
      from: probeIndexedDocs,
      count: probeSearchRows - probeIndexedDocs,
    );
    writing.stop();
    final secondPass = Stopwatch()..start();
    final second = await search.indexNow();
    secondPass.stop();

    // 3. The search: its plan and its time.
    const query = SearchQuery(text: _searchMarker, limit: 20);
    probe.reset();
    final answer = await search.search(query);
    final matching = [
      for (final statement in probe.statements)
        if (statement.sql.contains(' MATCH ')) statement,
    ];
    final plan = matching.isEmpty
        ? const <String>[]
        : await queryPlanOf(db, matching.first.sql, matching.first.args);
    final usesFts = plan.any((step) => step.contains('VIRTUAL TABLE INDEX'));
    final fullScans = [
      for (final step in plan)
        if (step.startsWith('SCAN ') &&
            !step.contains('VIRTUAL TABLE') &&
            !step.contains('USING') &&
            !step.contains('CONSTANT ROW') &&
            !step.contains('(subquery') &&
            !step.contains('CTE'))
          step,
    ];
    final times = <int>[];
    for (var i = 0; i < 9; i++) {
      final watch = Stopwatch()..start();
      await search.search(query);
      times.add(watch.elapsedMicroseconds);
    }
    times.sort();
    final median = Duration(microseconds: times[times.length ~/ 2]);
    const expected = probeSearchRows ~/ 100;

    final evidence =
        '$probeIndexedDocs rows: ${first.indexed} documents indexed in '
        '${firstPass.elapsedMilliseconds} ms, written in '
        '${documentTransactions.length} transaction(s) '
        '(${documentTransactions.join(', ')} document writes), '
        '$otherTransactions other transaction(s), $outside write(s) outside '
        'one. ${probeSearchRows - probeIndexedDocs} more rows written in '
        '${writing.elapsedMilliseconds} ms, indexed (${second.indexed}) in '
        '${secondPass.elapsedMilliseconds} ms. "$_searchMarker" over '
        '$probeSearchRows rows: ${answer.total} hit(s) (expected $expected), '
        'median ${(median.inMicroseconds / 1000).toStringAsFixed(1)} ms of '
        '${times.length} (budget ${probeSearchBudget.inMilliseconds} ms). '
        'Plan of the MATCH: ${plan.join(' | ')}.';

    if (first.indexed == probeIndexedDocs &&
        documentTransactions.length == 1 &&
        outside == 0 &&
        second.indexed == probeSearchRows - probeIndexedDocs &&
        answer.total == expected &&
        usesFts &&
        fullScans.isEmpty &&
        median < probeSearchBudget) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The index was written in more than one transaction per batch, a '
      'search was not answered by the FTS index, or it took longer than '
      'the budget. ${fullScans.isEmpty ? '' : 'Full scans: $fullScans. '}'
      '$evidence',
    );
  } finally {
    try {
      // The rows, and the removals their triggers queue for them.
      await db.delete(db.quotes).go();
      await search.clear(userId: '');
      await search.clear(userId: ctx.user);
    } on Object {
      // Whatever is left goes at the start of the next run.
    }
    search.dispose();
    await db.close();
  }
}

/// Writes [count] quotations, numbered from [from], in one batch: every
/// hundredth carries [_searchMarker].
Future<void> _writeQuotes(
  AppDatabase db, {
  required int from,
  required int count,
}) {
  const words = [
    'harbour', 'lantern', 'meadow', 'compass', 'ledger', 'thicket', //
    'anchor', 'mirror', 'granite', 'willow', 'signal', 'ember',
  ];
  final at = DateTime.utc(2026, 9, 28);
  return db.batch(
    (batch) => batch.insertAll(db.quotes, [
      for (var i = from; i < from + count; i++)
        QuotesCompanion.insert(
          id: 'probe-quote-$i',
          author: 'Author ${i % 37}',
          body: [
            for (var w = 0; w < 8; w++) words[(i * 7 + w * 3) % words.length],
            if (i % 100 == 0) _searchMarker,
          ].join(' '),
          updatedAt: at.add(Duration(seconds: i)),
        ),
    ]),
  );
}

/// Whether [sql] writes a document into the index: its FTS table or its
/// lookup row.
bool _writesDocument(String sql) =>
    sql.contains('INSERT') &&
    (sql.contains('global_search') || sql.contains('search_lookup'));

// ---------------------------------------------------------------------------
// P19
// ---------------------------------------------------------------------------

/// P19: rows another device wrote at once — many of them in the same
/// millisecond — all arrive through a pull of small pages.
///
/// The client says where a page ends with `updatedSince` and `afterId`, the
/// last row's version and id (docs/backend-transport.md, "how the client
/// pages"). A server that serves the next page by `updatedSince` alone skips
/// every row that shares its version with the last row of a page.
Future<ScenarioOutcome> tiedRowsAllArrive(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 120, inner: ctx.client);
  final engine = _engine(
    ctx,
    client,
    config: const SyncConfig(pageSize: probeTiePageSize),
  );

  try {
    await engine.sync();
    final ids = <String>[];
    for (var burst = 0; burst < probeTieBursts; burst++) {
      final written = [
        for (var i = 0; i < probeTieBurst; i++) 'scenario-${_uuid.v4()}',
      ];
      await Future.wait([
        for (final id in written) _putOneOnServer(ctx, id, 'Written at once'),
      ]);
      ids.addAll(written);
    }
    final versions = <String, int>{};
    for (final row in await _serverRows(ctx)) {
      final version = '${row['updated_at']}';
      versions[version] = (versions[version] ?? 0) + 1;
    }
    final tied = versions.values.where((n) => n > 1).fold(0, (a, n) => a + n);

    Future<List<String>> missingLocally() async {
      final local = {
        for (final row in await ctx.db.select(ctx.db.todos).get()) row.id,
      };
      return [
        for (final id in ids)
          if (!local.contains(id)) id,
      ];
    }

    final from = client.requests.length;
    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    final lists = _lists(client, from);
    final missing = await missingLocally();
    // The next pull starts where the cursor went: past the rows skipped.
    final again = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    final stillMissing = await missingLocally();

    final evidence =
        '${ids.length} rows written $probeTieBurst at a time: '
        '${versions.length} distinct versions, $tied row(s) share theirs '
        'with another. Pulled $probeTiePageSize at a time: $lists list '
        'request(s), ${stats.pulled} row(s), '
        '${ids.length - missing.length} of ${ids.length} stored'
        '${missing.isEmpty ? '' : ' — missing ${missing.length}; the next '
                  'pull brought ${again.pulled} row(s), still missing '
                  '${stillMissing.length}'}.';

    if (missing.isEmpty) {
      return ScenarioOutcome.pass(
        '$evidence${tied == 0 ? ' (No two rows shared a version on this '
                  'server: nothing could be skipped.)' : ''}',
      );
    }
    return ScenarioOutcome.fail(
      'Rows another device wrote were skipped by the pull: the ones that '
      'share their version with the last row of a page. The server serves a '
      'page by updatedSince alone and ignores afterId, the position the '
      'client sends with it — and the cursor moves past them, so no later '
      'pull brings them either. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

/// What the server holds of `todos` for the scenario's user, tombstones
/// included.
Future<List<Map<String, dynamic>>> _serverRows(ScenarioContext ctx) async {
  final response = await ctx.get(
    Uri.parse('${ctx.backendUrl}/$_kind?limit=1000&includeDeleted=true'),
    headers: ctx.authorization,
  );
  final items = (jsonDecode(response.body) as Map<String, dynamic>)['items'];
  return (items as List<dynamic>).cast<Map<String, dynamic>>();
}

// ---------------------------------------------------------------------------
// P20
// ---------------------------------------------------------------------------

/// P20 (QA SE-1, F25): discarding a stuck edit while a later edit of the same
/// row is queued hands the row over to the later one — it goes out as a
/// plain PUT on the server's version (no `409` from this device itself), and
/// without the discarded edit, which the row loses too.
Future<ScenarioOutcome> discardHandsTheRowOver(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  const budget = 5;
  final engine = _engine(
    ctx,
    client,
    config: const SyncConfig(maxOutboxTryCount: budget),
  );

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Kept title');
    final id = synced.id;
    final path = '/$_kind/$id';
    await _simulate(ctx, 'fail_writes', {
      'status': 422,
      'requests': 100,
      'id': id,
    });
    await _editLikeTheApp(ctx.db, id, title: 'Refused title');
    for (var i = 0; i < budget; i++) {
      await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    }
    final stuck = (await engine.getStuckOperations()).length;
    await _editPriorityLikeTheApp(ctx.db, id, priority: 1);
    await _simulate(ctx, 'fail_writes', {'status': 422, 'requests': 0});

    await engine.dropStuckOperations();
    final left = [
      for (final op in await ctx.db.takeOutbox(limit: 100))
        if (op.id == id) op,
    ];
    final later = left.length == 1 ? left.single as UpsertOp : null;
    final row = (await _todoIn(ctx.db, id))!;

    final from = client.responses.length;
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final answers = [
      for (final response in client.responses.skip(from))
        if (response.url.path.endsWith(path)) response.status,
    ];
    final server = await _serverTodo(ctx, id);

    final evidence =
        'Stuck $stuck, then a later edit (priority) queued; after the '
        'discard: ${left.length} op(s) left, based on '
        '${later?.baseUpdatedAt?.toIso8601String()} — the server\'s version '
        '${synced.updatedAt.toIso8601String()}, carrying title '
        '"${later?.payloadJson['title']}", priority '
        '${later?.payloadJson['priority']}; the row shows "${row.title}", '
        'priority ${row.priority}. The next push: PUT(s) answered $answers, '
        'conflicts ${stats.conflicts}; the server has "${server['title']}", '
        'priority ${server['priority']}.';

    if (stuck == 1 &&
        later != null &&
        later.baseUpdatedAt == synced.updatedAt &&
        later.payloadJson['title'] == synced.title &&
        later.payloadJson['priority'] == 1 &&
        row.title == synced.title &&
        row.priority == 1 &&
        _listEquals(answers, [200]) &&
        stats.conflicts == 0 &&
        server['title'] == synced.title &&
        server['priority'] == 1) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Discarding the stuck edit did not hand the row over to the later one: '
      'it went out on a version the server never had (a conflict with this '
      'device itself), or it carried the discarded edit to the server. '
      '$evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P21
// ---------------------------------------------------------------------------

/// P21 (QA SE-2, F13): an edit made after a failed send is an operation of
/// its own, based on the server version the device holds — the failed one's
/// base — not on this device's own write time; both go out without a
/// conflict once the server is back.
Future<ScenarioOutcome> editBehindAFailedSendIsBasedOnTheServer(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final engine = _engine(ctx, client);

  try {
    final synced = await _createAndSync(ctx, engine, title: 'Sent twice');
    final id = synced.id;
    final path = '/$_kind/$id';
    await _simulate(ctx, 'fail_writes', {
      'status': 503,
      'requests': 1,
      'id': id,
    });
    await _editLikeTheApp(ctx.db, id, title: 'First edit');
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final ownWrite = (await _todoIn(ctx.db, id))!.updatedAt;
    await _editPriorityLikeTheApp(ctx.db, id, priority: 2);
    final entries = await engine.getOutboxEntries(ids: {id});

    final from = client.responses.length;
    final stats = await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    final answers = [
      for (final response in client.responses.skip(from))
        if (response.url.path.endsWith(path)) response.status,
    ];
    final server = await _serverTodo(ctx, id);

    String at(DateTime? time) => time?.toIso8601String() ?? 'none';
    final evidence =
        'After a 503: ${entries.length} op(s) for the row; op 1 based on '
        '${at(entries.firstOrNull?.baseUpdatedAt)}, op 2 on '
        '${at(entries.length > 1 ? entries[1].baseUpdatedAt : null)} — the '
        'server\'s version ${at(synced.updatedAt)}, this device\'s own write '
        '${at(ownWrite)}. Once the server is back: PUT(s) answered $answers, '
        'conflicts ${stats.conflicts}; the server has "${server['title']}", '
        'priority ${server['priority']}.';

    if (entries.length == 2 &&
        entries[0].baseUpdatedAt == synced.updatedAt &&
        entries[1].baseUpdatedAt == synced.updatedAt &&
        _listEquals(answers, [200, 200]) &&
        stats.conflicts == 0 &&
        server['title'] == 'First edit' &&
        server['priority'] == 2) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The edit queued behind the failed send is based on a version the '
      'server never had — this device\'s own write time — or the two did '
      'not go out cleanly. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P22
// ---------------------------------------------------------------------------

/// P22: rows another device wrote, and deleted most of.
const probeNewDeviceRows = 100;
const probeNewDeviceDeleted = 90;

/// P22 (QA SE-4, F9): a new device's first pull stores the rows that are
/// there and not the tombstones of rows it never had, and counts no
/// deletions for them.
Future<ScenarioOutcome> newDeviceSkipsForeignTombstones(
  ScenarioContext ctx,
) async {
  final db = ctx.openDatabase(_probeDatabase);
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));
  var upserts = 0;
  var deletes = 0;
  var unknownDeletes = 0;
  final subscription = engine.events.listen((event) {
    if (event is CacheUpdateEvent) {
      upserts += event.upserts;
      deletes += event.deletes;
      unknownDeletes += event.unknownDeletes;
    }
  });

  try {
    await _wipe(db);
    final ids = <String>[];
    for (var i = 0; i < probeNewDeviceRows; i++) {
      final id = 'scenario-${_uuid.v4()}';
      await _putOneOnServer(ctx, id, 'Written elsewhere ${i + 1}');
      ids.add(id);
    }
    for (final id in ids.take(probeNewDeviceDeleted)) {
      final response = await ctx.delete(
        Uri.parse('${ctx.backendUrl}/$_kind/$id'),
        headers: ctx.authorization,
      );
      if (response.statusCode >= 300) {
        throw StateError('deleting a todo failed: ${response.statusCode}');
      }
    }

    // The new device: nothing local, no cursor — its first sync pulls all.
    final stats = await engine.sync();
    await _eventsDelivered();
    final rows = await db.select(db.todos).get();
    final tombstonesStored = rows.where((row) => row.deletedAt != null).length;
    const expectedStored = probeNewDeviceRows - probeNewDeviceDeleted;

    final evidence =
        '$probeNewDeviceRows rows written on another device, '
        '$probeNewDeviceDeleted of them deleted there. A new device\'s first '
        'pull: ${stats.pulled} received; ${rows.length} stored '
        '($tombstonesStored of them tombstones); CacheUpdateEvent: upserts '
        '$upserts, deletions $deletes, tombstones of rows never here '
        '$unknownDeletes.';

    if (stats.pulled == probeNewDeviceRows &&
        rows.length == expectedStored &&
        tombstonesStored == 0 &&
        upserts == expectedStored &&
        deletes == 0 &&
        unknownDeletes == probeNewDeviceDeleted) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The first pull stored or counted the tombstones of rows this device '
      'never had. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P23
// ---------------------------------------------------------------------------

/// P23: a run that fails ends with a `SyncErrorEvent` that names it — the
/// `runId` of its `SyncRunStarted` and its kind — instead of a
/// `SyncCompleted`, so that a log can close the run it opened.
Future<ScenarioOutcome> failedRunIsNamed(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engine(ctx, client);
  final events = <SyncEvent>[];
  final subscription = engine.events.listen(events.add);

  try {
    await engine.sync();
    await _simulate(ctx, 'fail_lists', {'status': 503, 'requests': 1});
    events.clear();
    Object? thrown;
    try {
      await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    } on Object catch (e) {
      thrown = e;
    }
    await _eventsDelivered();

    final started = events.whereType<SyncRunStarted>().toList();
    final errors = events.whereType<SyncErrorEvent>().toList();
    final completed = events.whereType<SyncCompleted>().toList();
    final run = started.length == 1 ? started.single : null;
    final error = errors.length == 1 ? errors.single : null;

    final evidence =
        'A pull answered 503: sync() threw '
        '${thrown == null ? 'nothing' : _nameOf(thrown)}; runs started '
        '${[for (final s in started) '#${s.runId} ${s.kinds.join(',')}']}; '
        'SyncErrorEvent(s) ${[for (final e in errors) '${e.phase.name} run #${e.runId} kind ${e.kind}']}; '
        'SyncCompleted ${[for (final c in completed) '#${c.runId}']}.';

    if (thrown is SyncException &&
        run != null &&
        error != null &&
        error.runId == run.runId &&
        error.kind == _kind &&
        error.phase == SyncPhase.pull &&
        completed.isEmpty) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The failed run is not named by its error: a log cannot tell which run '
      'ended. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P24
// ---------------------------------------------------------------------------

/// P24: with `SyncConfig(eventsCarryRows: true)` the events carry what a log
/// shows — the pushed row and the server's answer, a pulled page's rows —
/// and a merge made by the `merge` strategy is announced with the fields
/// each side gave (`DataMergedEvent`), not only one `autoPreserve` makes.
Future<ScenarioOutcome> eventsCarryWhatALogShows(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engineOn(
    ctx.db,
    _transport(ctx, client),
    config: SyncConfig(
      eventsCarryRows: true,
      mergeFunction: (local, server) => {...server, 'title': local['title']},
    ),
    tableConflictConfigs: const {
      _kind: TableConflictConfig(strategy: ConflictStrategy.merge),
    },
  );
  final events = <SyncEvent>[];
  final subscription = engine.events.listen(events.add);

  try {
    await engine.sync();
    final created = (await _queueNew(ctx.db, 1, title: 'Logged')).single;
    events.clear();
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await _eventsDelivered();
    final pushed = events.whereType<OperationPushedEvent>().firstOrNull;

    // A conflict the merge strategy settles: a title here, a priority there.
    await _editLikeTheApp(ctx.db, created, title: 'Renamed here');
    await _prioritizeOnServer(ctx, created, priority: 1);
    events.clear();
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await _eventsDelivered();
    final merge = events.whereType<DataMergedEvent>().firstOrNull;

    await _prioritizeOnServer(ctx, created, priority: 2);
    events.clear();
    await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    await _eventsDelivered();
    final pulledIds = [
      for (final page in events.whereType<PullPageProcessedEvent>())
        for (final row in page.rows ?? const <Map<String, Object?>>[])
          row['id'],
    ];

    final evidence =
        'Pushed a new todo: payload title "${pushed?.payload?['title']}", '
        'the server\'s answer version ${pushed?.serverData?['updated_at']}. '
        'A merge (merge strategy): DataMergedEvent '
        '${merge == null ? 'none' : 'local ${merge.localFields.toList()..sort()}, '
                  'server ${merge.serverFields.toList()..sort()}, merged title '
                  '"${merge.mergedData['title']}", priority ${merge.mergedData['priority']}'}. '
        'A pull: PullPageProcessedEvent rows $pulledIds.';

    if (pushed != null &&
        pushed.entityId == created &&
        pushed.payload?['title'] == 'Logged 1' &&
        pushed.serverData?['updated_at'] != null &&
        merge != null &&
        merge.localFields.contains('title') &&
        merge.serverFields.contains('priority') &&
        merge.mergedData['title'] == 'Renamed here' &&
        merge.mergedData['priority'] == 1 &&
        pulledIds.contains(created)) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The events do not carry what a log shows: a row, the server\'s '
      'answer, a page, or the merge. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P25
// ---------------------------------------------------------------------------

/// P25: the outbox as an app watches it — one row's entries (every item's
/// sync badge, `watchOutboxEntry`), one kind's, every kind's — is read
/// through an index: one row's through `(kind, entity_id)`, not by walking
/// every operation of its kind; one kind's through `(kind, ts)`, unsorted.
Future<ScenarioOutcome> watchedOutboxIsIndexed(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _engineOn(db, _transport(ctx, client));

  try {
    await _wipe(db);
    await engine.sync(); // creates the indexes on a database without them
    await db.batch(
      (b) => b.insertAll(db.syncOutbox, [
        for (var i = 0; i < probeQueuedOps; i++)
          SyncOutboxCompanion.insert(
            opId: 'probe-$i',
            kind: i.isEven ? _kind : 'notes',
            entityId: 'entity-${i % (probeQueuedOps ~/ 3)}',
            op: 'upsert',
            ts: 1700000000000 + i,
            payload: Value(jsonEncode({'id': 'entity-$i'})),
          ),
      ]),
    );

    const runs = 20;
    final shapes = <String, Future<List<OutboxEntry>> Function()>{
      'one row': () => engine.watchOutboxEntry(_kind, 'entity-8').first,
      'one kind': () => engine.watchOutboxEntries(kinds: {_kind}).first,
      'two kinds': () =>
          engine.watchOutboxEntries(kinds: {_kind, 'notes'}).first,
    };
    final plans = <String, List<String>>{};
    final times = <String, String>{};
    final found = <String, int>{};
    for (final MapEntry(key: shape, value: read) in shapes.entries) {
      probe.reset();
      found[shape] = (await read()).length;
      final statement = probe.statements.lastWhere(
        (s) => s.sql.contains('LEFT JOIN'),
      );
      plans[shape] = await queryPlanOf(db, statement.sql, statement.args);
      final watch = Stopwatch()..start();
      for (var i = 0; i < runs; i++) {
        await read();
      }
      times[shape] = (watch.elapsedMicroseconds / runs / 1000).toStringAsFixed(
        2,
      );
    }

    bool uses(String shape, String index) =>
        plans[shape]!.first.contains(index);
    bool sorts(String shape) =>
        plans[shape]!.any((step) => step.contains('TEMP B-TREE'));
    final evidence =
        'With $probeQueuedOps operations queued (average of $runs reads): '
        '${[for (final shape in shapes.keys) '$shape — ${found[shape]} entries, ${times[shape]} ms, plan ${plans[shape]!.join(' | ')}'].join('; ')}.';

    if (uses('one row', 'idx_sync_outbox_kind_entity') &&
        uses('one kind', 'idx_sync_outbox_kind_ts') &&
        !sorts('one kind') &&
        plans.values.every(
          (plan) => plan
              .where((step) => step.contains('sync_outbox '))
              .every((step) => step.contains('INDEX')),
        )) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The outbox an app watches is not read through the index that fits: '
      'one row\'s entries walk every operation of its kind, or a query '
      'scans or sorts the queue. $evidence',
    );
  } finally {
    engine.dispose();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P26
// ---------------------------------------------------------------------------

/// P26: the wait a server asks for (`Retry-After`, seconds).
const probeRetryAfterSeconds = 2;

/// P26 (QA RT-2): a `503` that says `Retry-After: 2` is not tried again
/// before those 2 s — not after the transport's backoff, not after the
/// engine's own (200 ms here) — and it costs the operation no attempt. The
/// demo's backend sends no `Retry-After`: a layer in front of it adds one to
/// its `503`s.
Future<ScenarioOutcome> retryAfterIsHonoured(ScenarioContext ctx) async {
  final server = _RetryAfterServer(ctx.client);
  final client = RecordingClient(maxRequests: 40, inner: server);
  final engine = _engineOn(
    ctx.db,
    _transport(ctx, client),
    config: SyncConfig(
      pushOnEnqueue: true,
      enqueuePushDebounce: const Duration(milliseconds: 50),
      backoffMin: probeBackoff.first,
      backoffMultiplier: probeBackoff.factor,
      backoffMax: probeBackoff.cap,
    ),
  );
  final completed = <SyncCompleted>[];
  final subscription = engine.events.listen((event) {
    if (event is SyncCompleted) completed.add(event);
  });

  try {
    await engine.sync();
    final id = 'scenario-${_uuid.v4()}';
    final path = '/$_kind/$id';
    await _simulate(ctx, 'fail_writes', {
      'status': 503,
      'requests': 1,
      'id': id,
    });
    final now = DateTime.now().toUtc();
    await _writer(ctx.db).insertAndEnqueue(
      Todo(id: id, title: 'Waits as the server asks', updatedAt: now),
      localTimestamp: now,
    );
    final scheduled = await _until(
      () => client.responses.any(
        (r) => r.url.path.endsWith(path) && r.status == 503,
      ),
    );
    await _eventsDelivered();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final entry = (await engine.getOutboxEntries(ids: {id})).firstOrNull;
    final nextIn = entry?.nextAttemptAt?.difference(DateTime.now().toUtc());
    final delivered = await _until(
      () => completed.any((run) => (run.stats?.pushed ?? 0) > 0),
      timeout: const Duration(seconds: probeRetryAfterSeconds + 6),
    );

    final sentAt = [
      for (var i = 0; i < client.requests.length; i++)
        if (client.requests[i].method == 'PUT' &&
            client.requests[i].url.path.endsWith(path))
          client.sentAt[i],
    ];
    final answers = [
      for (final r in client.responses)
        if (r.url.path.endsWith(path)) r.status,
    ];
    final gap = sentAt.length > 1 ? sentAt[1] - sentAt[0] : null;

    final evidence =
        'The PUT answered ${answers.join(', then ')} (the 503 with '
        'Retry-After: $probeRetryAfterSeconds); the next PUT '
        '${gap == null ? 'never came' : 'after ${(gap.inMilliseconds / 1000).toStringAsFixed(2)} s'} '
        '(the engine\'s own backoff ${probeBackoff.first.inMilliseconds} ms '
        'not used); while it waited: tryCount ${entry?.tryCount}, next '
        'attempt in ${nextIn == null ? 'none' : '${(nextIn.inMilliseconds / 1000).toStringAsFixed(1)} s'}, '
        'last error ${entry?.lastError}; delivered: $delivered.';

    if (scheduled &&
        delivered &&
        _listEquals(answers, [503, 200]) &&
        gap != null &&
        gap >= const Duration(seconds: probeRetryAfterSeconds) &&
        entry != null &&
        entry.tryCount == 0) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The server\'s Retry-After was not honoured: the send was tried again '
      'before it allowed, or the wait cost the operation an attempt. '
      '$evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
    server.close();
  }
}

/// The demo's backend with a `Retry-After` on its `503`s, which it does not
/// send itself.
final class _RetryAfterServer extends http.BaseClient {
  /// [inner] is the scenario's client; `null` for one of this server's own.
  new(this._inner);

  final http.Client? _inner;
  late final http.Client _client = _inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _client.send(request);
    if (response.statusCode != 503) return response;
    return http.StreamedResponse(
      response.stream,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: {...response.headers, 'retry-after': '$probeRetryAfterSeconds'},
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
    );
  }

  @override
  void close() {
    if (_inner == null) _client.close();
  }
}

// ---------------------------------------------------------------------------
// P27
// ---------------------------------------------------------------------------

/// P27: rows on the server, and the page size they are pulled with.
const probeExpiryRows = 25;
const probeExpiryPageSize = 10;

/// P27 (QA RT-3): a `401` on page 2 of a pull — a token that expires in the
/// middle of it — costs one renewal and the same page asked for again: the
/// pull goes on from page 2, not from page 1, and the kind's sync does not
/// fail.
Future<ScenarioOutcome> expiryMidPullResumes(ScenarioContext ctx) async {
  final db = ctx.openDatabase(_probeDatabase);
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final auth = AuthClient(
    backendUrl: Uri.parse(ctx.backendUrl),
    client: ctx.client,
  );
  final issued = <String>[];
  var renewals = 0;
  final engine = _engineOn(
    db,
    _transport(
      ctx,
      client,
      refreshToken: () async {
        renewals++;
        final token = await auth.login(ctx.user);
        issued.add(token);
        return 'Bearer $token';
      },
    ),
    config: const SyncConfig(pageSize: probeExpiryPageSize),
  );

  try {
    await _wipe(db);
    await _putOnServer(ctx, probeExpiryRows, title: 'Paged');
    // Page 1 goes through; page 2 is refused as if the token had expired.
    await _simulate(ctx, 'fail_lists', {
      'after': 1,
      'requests': 1,
      'status': 401,
    });
    final from = client.requests.length;
    Object? thrown;
    SyncStats? stats;
    try {
      stats = await engine.sync();
    } on Object catch (e) {
      thrown = e;
    }

    final lists = [
      for (var i = from; i < client.requests.length; i++)
        if (client.requests[i].method == 'GET' &&
            client.requests[i].url.path.endsWith('/$_kind'))
          client.requests[i],
    ];
    final statuses = [
      for (final r in client.responses)
        if (r.method == 'GET' && r.url.path.endsWith('/$_kind')) r.status,
    ];
    String at(http.BaseRequest request) =>
        request.url.queryParameters['afterId'] ?? 'the start';
    final rows = await db.select(db.todos).get();
    final distinct = {for (final row in rows) row.id}.length;

    final evidence =
        '$probeExpiryRows rows, pulled $probeExpiryPageSize a page; the list '
        'requests were answered ${statuses.join(', ')}, from '
        '${lists.map(at).join(' / ')}; $renewals renewal(s); sync() '
        '${thrown == null ? 'returned, pulled ${stats?.pulled}' : 'threw ${_nameOf(thrown)}'}; '
        '${rows.length} row(s) stored, $distinct distinct.';

    if (thrown == null &&
        renewals == 1 &&
        _listEquals(statuses, [200, 401, 200, 200]) &&
        lists.length == 4 &&
        at(lists[2]) == at(lists[1]) &&
        at(lists[1]) != at(lists[0]) &&
        stats?.pulled == probeExpiryRows &&
        rows.length == probeExpiryRows &&
        distinct == probeExpiryRows) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A token that expired between two pages of a pull was not renewed '
      'once and the pull resumed from the refused page: it started over, '
      'failed the kind, or stored rows twice. $evidence',
    );
  } finally {
    engine.dispose();
    for (final token in issued) {
      try {
        await auth.logout(token);
      } on Object {
        // Gone with the server's memory.
      }
    }
    auth.close();
    client.close();
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P28
// ---------------------------------------------------------------------------

/// P28 (QA WK-1, F4): live updates refused for an expired sign-in (`/ws`
/// closes with 4401) renew it through the listener's `onRefused` and are
/// back at once — not retried with the stale token every 15–30 s, which
/// nothing renewed. Needs the demo's backend: the one in memory has no
/// WebSocket feed.
Future<ScenarioOutcome> refusedFeedRenewsItsSignIn(ScenarioContext ctx) async {
  final backend = Uri.parse(ctx.backendUrl);
  final auth = AuthClient(backendUrl: backend, client: ctx.client);
  final issued = <String>[];
  // An expired sign-in: a token the server has forgotten.
  final stale = await auth.login(ctx.user);
  await auth.logout(stale);
  var current = stale;
  final handshakes = <String>[];
  final refusals = <String>[];
  final states = <String>[];
  final channel = WebSocketWakeChannel(
    url: backend.replace(
      scheme: backend.scheme == 'https' ? 'wss' : 'ws',
      path: '/ws',
    ),
    parse: (_) => null,
    authProvider: () async {
      handshakes.add(current == stale ? 'stale' : 'renewed');
      return WebSocketAuth(
        query: {'token': current},
        headers: {'Authorization': 'Bearer $current'},
      );
    },
  );
  final listener = SocketWakeListener<SyncDatabaseMixin>.channel(
    channel: channel,
    onWake: (_) async {},
    catchUp: () async {},
    onRefused: (reason) async {
      refusals.add(reason);
      final token = await auth.login(ctx.user);
      issued.add(token);
      current = token;
    },
    reconnectionDelay: const Duration(seconds: 1),
    reconnectionDelayMax: const Duration(seconds: 8),
  );
  void noteState() {
    final state = listener.status.value.state.name;
    if (states.isEmpty || states.last != state) states.add(state);
  }

  listener.status.addListener(noteState);
  final watch = Stopwatch();

  try {
    watch.start();
    await listener.start();
    // The feed finishes the handshake before it closes with 4401: a
    // connection counts once it was made with the renewed token, and holds.
    final renewedAndConnected = await _until(
      () =>
          issued.isNotEmpty &&
          listener.status.value.state == WakeLinkState.connected,
      timeout: const Duration(seconds: 10),
    );
    watch.stop();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final connected =
        renewedAndConnected &&
        listener.status.value.state == WakeLinkState.connected;

    final evidence =
        'An expired sign-in (signed out on the server): handshakes '
        '${handshakes.join(', ')}; refused ${refusals.length} time(s) '
        '(${refusals.join(' | ')}); renewed ${issued.length} time(s); '
        '${connected ? 'connected with the renewed token after ${watch.elapsedMilliseconds} ms, and held' : 'not connected with a renewed token that held'}; '
        'states ${states.join(' → ')}.';

    if (connected &&
        refusals.length == 1 &&
        issued.length == 1 &&
        _listEquals(handshakes, ['stale', 'renewed'])) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Live updates refused for an expired sign-in did not renew it and '
      'reconnect at once. $evidence',
    );
  } finally {
    listener.status.removeListener(noteState);
    await listener.dispose();
    for (final token in issued) {
      try {
        await auth.logout(token);
      } on Object {
        // Gone with the server's memory.
      }
    }
    auth.close();
  }
}

// ---------------------------------------------------------------------------
// P29
// ---------------------------------------------------------------------------

/// P29 (QA WK-3): a wake that arrives during a full resync joins it — no
/// pull beside the resync's pages — and, when the resync has pulled its kind
/// already, pulls that kind once more after it: the change the wake
/// announced arrives. A layer holds the resync's pull of notes, the second
/// kind, while another device writes a todo and its wake asks for todos.
Future<ScenarioOutcome> wakeDuringResyncCatchesUp(ScenarioContext ctx) async {
  final gate = _HeldPulls(ctx.client, heldPath: '/notes');
  final client = RecordingClient(maxRequests: 40, inner: gate);
  final engine = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: _transport(ctx, client),
    // Pulled in this order: todos, then notes.
    tables: [todoSyncTable(ctx.db), noteSyncTable(ctx.db)],
  );
  final started = <SyncRunStarted>[];
  final subscription = engine.events.listen((event) {
    if (event is SyncRunStarted) started.add(event);
  });

  try {
    final resync = engine.fullResync();
    final held = await _until(() => gate.holding);
    final todosDuring = _lists(client, 0);
    final id = 'scenario-${_uuid.v4()}';
    await _putOneOnServer(ctx, id, 'Written during the resync');
    final wake = engine.sync(
      pushKinds: {_kind},
      pullKinds: {_kind},
      trigger: SyncTrigger.wake,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final todosBeside = _lists(client, 0) - todosDuring;
    gate.release();
    await resync;
    await wake;
    await _eventsDelivered();
    final todosAfter = _lists(client, 0) - todosDuring - todosBeside;
    final arrived = await _todoIn(ctx.db, id) != null;

    final evidence =
        'The resync\'s pull of notes held: $held. Todo list requests: '
        '$todosDuring by the resync, $todosBeside beside it while the wake '
        'waited, $todosAfter after it; the todo written during the resync is '
        'here: $arrived. Runs started: '
        '${[for (final run in started) '#${run.runId} ${run.trigger.name} ${run.kinds.join(',')}']}.';

    if (held &&
        todosDuring == 1 &&
        todosBeside == 0 &&
        todosAfter == 1 &&
        arrived) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'The wake did not join the full resync and catch up after it: it '
      'pulled beside the resync, or the change it announced did not arrive. '
      '$evidence',
    );
  } finally {
    gate.release();
    await subscription.cancel();
    engine.dispose();
    client.close();
    gate.close();
  }
}

/// The demo's backend, with the list requests of [heldPath] held until
/// [release]d.
final class _HeldPulls extends http.BaseClient {
  /// [inner] is the scenario's client; `null` for one of this layer's own.
  new(this._inner, {required this.heldPath});

  final http.Client? _inner;
  late final http.Client _client = _inner ?? http.Client();
  final String heldPath;
  final _released = Completer<void>();

  /// Whether a request is being held.
  bool holding = false;

  void release() {
    if (!_released.isCompleted) _released.complete();
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' &&
        request.url.path.endsWith(heldPath) &&
        !_released.isCompleted) {
      holding = true;
      await _released.future;
    }
    return _client.send(request);
  }

  @override
  void close() {
    if (_inner == null) _client.close();
  }
}

// ---------------------------------------------------------------------------
// P30
// ---------------------------------------------------------------------------

/// P30 (QA N17, the labs round's hook): two engines on one database, the
/// app's arrangement — the session's for the todos, plain requests, and the
/// readings' own with a batch transport — each with a queue and each set to
/// send right after a write. The readings' engine is made second, which used
/// to take the session's push-after-write away. Each engine sends only its
/// own kinds: the session's full resync leaves the reading the server
/// refused queued, where it used to send it as `PUT /readings/<id>` (400).
Future<ScenarioOutcome> enginesSendTheirOwnKinds(ScenarioContext ctx) async {
  final sessionClient = RecordingClient(maxRequests: 40, inner: ctx.client);
  final readingsClient = RecordingClient(maxRequests: 40, inner: ctx.client);
  const eager = SyncConfig(
    pushOnEnqueue: true,
    enqueuePushDebounce: Duration(milliseconds: 50),
  );
  final session = _engineOn(
    ctx.db,
    _transport(ctx, sessionClient),
    config: eager,
  );
  final readings = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: RestTransport(
      base: Uri.parse(ctx.backendUrl),
      token: ctx.bearer,
      client: readingsClient,
      enableBatch: true,
      maxRetries: 0,
      backoffMin: const Duration(milliseconds: 1),
    ),
    tables: [readingSyncTable(ctx.db)],
    config: eager,
  );
  final readingIds = <String>[];

  try {
    // The todo, written after both engines were made.
    final todo = (await _queueNew(
      ctx.db,
      1,
      title: 'Sent by its engine',
    )).single;
    final todoSent = await _until(
      () => sessionClient.requests.any(
        (r) => r.method == 'PUT' && r.url.path.endsWith('/$_kind/$todo'),
      ),
    );

    // Two readings, one the server refuses.
    final writer = SyncWriter<AppDatabase>(ctx.db)
        .forTable(readingSyncTable(ctx.db));
    final now = DateTime.now().toUtc();
    for (final value in [21.5, Reading.outOfRange]) {
      final reading = Reading(
        id: 'scenario-${_uuid.v4()}',
        sensor: 'thermometer',
        value: value,
        takenAt: now,
        updatedAt: now,
      );
      readingIds.add(reading.id);
      await writer.insertAndEnqueue(reading, localTimestamp: now);
    }
    final batchSent = await _until(
      () => readingsClient.responses.any((r) => r.url.path.endsWith('/batch')),
    );
    await _settled(() => readingsClient.requests.length);
    final queuedBefore = await _queuedReadings(ctx.db);

    final requestsBefore = sessionClient.requests.length;
    final resync = await session.fullResyncRun();
    final ofResync = sessionClient.requests.skip(requestsBefore).toList();
    final queuedAfter = await _queuedReadings(ctx.db);

    int count(List<http.BaseRequest> requests, String method, String path) => [
      for (final r in requests)
        if (r.method == method && r.url.path.contains(path)) r,
    ].length;
    final sessionPuts = count(sessionClient.requests, 'PUT', '/$_kind/');
    final sessionReadings = count(sessionClient.requests, 'PUT', '/readings/');
    final sessionBatches = count(sessionClient.requests, 'POST', '/batch');
    final readingsBatches = count(readingsClient.requests, 'POST', '/batch');
    final readingsTodos = count(readingsClient.requests, 'PUT', '/$_kind/');
    final resyncReadings = count(ofResync, 'PUT', '/readings/');

    final evidence =
        'Engines: the session\'s ($_kind), then the readings\' '
        '(${FeatureKinds.readings}), both sending right after a write. The todo went out by itself through the session\'s engine: '
        '$todoSent (PUT /$_kind $sessionPuts, through the readings\' engine '
        '$readingsTodos); the readings through theirs: $batchSent (POST '
        '/batch $readingsBatches, through the session\'s $sessionBatches), '
        '${queuedBefore.length} of 2 left queued (refused). The session\'s '
        'full resync: ${resync.stats.pushed} pushed, '
        '${resync.stats.errors} error(s), PUT /readings $resyncReadings; '
        'readings queued ${queuedBefore.length} → ${queuedAfter.length}; '
        'PUT /readings by the session\'s engine in all: $sessionReadings.';

    if (todoSent &&
        batchSent &&
        sessionPuts == 1 &&
        readingsTodos == 0 &&
        sessionBatches == 0 &&
        readingsBatches >= 1 &&
        sessionReadings == 0 &&
        resync.stats.errors == 0 &&
        queuedBefore.length == 1 &&
        _listEquals(queuedAfter, queuedBefore)) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'An engine sent another engine\'s kind, or lost its push after a '
      'write to the engine made after it. $evidence',
    );
  } finally {
    session.dispose();
    readings.dispose();
    sessionClient.close();
    readingsClient.close();
    await (ctx.db.delete(
      ctx.db.readings,
    )..where((t) => t.id.isIn(readingIds))).go();
  }
}

/// The ids of the readings queued, in the order they are sent.
Future<List<String>> _queuedReadings(AppDatabase db) async => [
  for (final entry in await db.getOutboxEntries(
    kinds: const {FeatureKinds.readings},
  ))
    entry.entityId,
];

// ---------------------------------------------------------------------------
// P31
// ---------------------------------------------------------------------------

/// P31 (QA N1): a damaged search index is its user's. On a database of its
/// own, user A's notes table is damaged for real — its postings emptied
/// behind SQLite's back, that one table and no other — and user B signs
/// in: B's start, pass and search work (every start of anybody's used to
/// fail with `fts5: corruption found` once one table was damaged). A signs
/// in again: the search answers from the todos and names the notes, and
/// the next pass builds them again. `simulateDamage` then does the same to
/// A's notes without touching a table.
Future<ScenarioOutcome> damagedIndexIsItsUsers(ScenarioContext ctx) async {
  final db = ctx.openDatabase(_searchProbeDatabase);
  final search = SearchEngine<AppDatabase>(
    db: db,
    config: appSearchConfig.copyWith(
      // The probe indexes by hand: no pass of the engine's own in between.
      indexDebounce: const Duration(minutes: 10),
    ),
    tables: [db.todos, db.notes],
  );
  final a = '${ctx.user}-a';
  final b = '${ctx.user}-b';
  final rebuilt = <Set<String>>[];
  final events = search.events.listen((event) {
    if (event is RebuildStarted) rebuilt.add(event.kinds);
  });
  const query = SearchQuery(text: 'lantern');
  final at = DateTime.utc(2026, 9, 29);

  Future<void> write(String user) async {
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            id: 'probe-todo-$user',
            userId: Value(user),
            title: 'Buy a lantern',
            updatedAt: at,
          ),
        );
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: 'probe-note-$user',
            userId: Value(user),
            title: 'Lantern repair notes',
            updatedAt: at,
          ),
        );
  }

  Future<int> postings(String table) async =>
      (await db
              .customSelect('SELECT COUNT(*) AS n FROM ${table}_data')
              .getSingle())
          .read<int>('n');

  String kindsOf(SearchResults results) =>
      '${results.total} hit(s) from ${results.totalsByKind.keys.toList()}, '
      'failedKinds ${results.failedKinds.keys.toList()}';

  Future<String?> attempt(Future<void> Function() step) async {
    try {
      await step();
      return null;
    } on Object catch (error) {
      return '$error'.split('\n').first;
    }
  }

  try {
    await _clearSearchProbe(db, search, [a, b]);
    await write(a);
    await search.start(userId: a);
    await search.indexNow();
    final notesOfA = _searchTableOf('notes', a);
    final tablesBefore = await _searchTables(db);
    await db.customStatement('DELETE FROM ${notesOfA}_data');

    // B, with A's table damaged.
    await write(b);
    final bStart = await attempt(() => search.start(userId: b));
    IndexStats? bPass;
    final bPassFailed = await attempt(
      () async => bPass = await search.indexNow(),
    );
    SearchResults? bSearch;
    final bSearchFailed = await attempt(
      () async => bSearch = await search.search(query),
    );

    // A again: named, then built again.
    final aStart = await attempt(() => search.start(userId: a));
    final during = await search.search(query);
    rebuilt.clear();
    await search.indexNow();
    await Future<void>.delayed(Duration.zero);
    final repairedKinds = [...rebuilt];
    final after = await search.search(query);

    // The same without a damaged table.
    final notesNow = _searchTableOf('notes', a, generation: 1);
    final before = await postings(notesNow);
    search.simulateDamage('notes');
    final simulated = await search.search(query);
    final untouched = await postings(notesNow) == before;
    rebuilt.clear();
    await search.indexNow();
    await Future<void>.delayed(Duration.zero);
    final simulatedRepair = [...rebuilt];
    final afterSimulation = await search.search(query);

    final evidence =
        'A\'s notes table ($notesOfA) damaged — its postings emptied, 1 of '
        '${tablesBefore.length} index table(s). B signed in: start '
        '${bStart ?? 'ok'}, pass ${bPassFailed ?? '${bPass?.indexed} indexed'}, '
        'search ${bSearchFailed ?? kindsOf(bSearch!)}. A signed in again: '
        'start ${aStart ?? 'ok'}; search ${kindsOf(during)}; the next pass '
        'rebuilt $repairedKinds; then ${kindsOf(after)}. simulateDamage'
        '(notes): ${kindsOf(simulated)}, the notes table untouched: '
        '$untouched; the next pass rebuilt $simulatedRepair; then '
        '${kindsOf(afterSimulation)}.';

    if (bStart == null &&
        bPassFailed == null &&
        bSearch != null &&
        bSearch!.failedKinds.isEmpty &&
        bSearch!.total == 2 &&
        aStart == null &&
        _listEquals(during.failedKinds.keys.toList(), ['notes']) &&
        during.total == 1 &&
        repairedKinds.any((kinds) => kinds.contains('notes')) &&
        after.failedKinds.isEmpty &&
        after.total == 2 &&
        _listEquals(simulated.failedKinds.keys.toList(), ['notes']) &&
        untouched &&
        simulatedRepair.any((kinds) => kinds.contains('notes')) &&
        afterSimulation.failedKinds.isEmpty &&
        afterSimulation.total == 2) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A damaged index was not its user\'s alone, or was not named and '
      'built again. $evidence',
    );
  } finally {
    await events.cancel();
    try {
      await _clearSearchProbe(db, search, [a, b]);
    } on Object {
      // Whatever is left goes at the start of the next run.
    }
    search.dispose();
    await db.close();
  }
}

/// The FTS5 table of [kind] for [user], generation [generation] — by the
/// engine's naming: the user id's bytes in hex.
String _searchTableOf(String kind, String user, {int generation = 0}) =>
    'global_search__${kind}__u'
    '${utf8.encode(user).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}'
    '__g$generation';

/// The document tables of the search index in [db] — not their shadow
/// tables (`…_data`, `…_idx`, …).
Future<List<String>> _searchTables(AppDatabase db) async => [
  for (final row
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name "
            "GLOB 'global_search__*'",
          )
          .get())
    if (RegExp(r'^global_search__.+__g\d+$').hasMatch(row.read<String>('name')))
      row.read<String>('name'),
];

/// Removes what P31 writes: the rows, and every document of [users].
Future<void> _clearSearchProbe(
  AppDatabase db,
  SearchEngine<AppDatabase> search,
  List<String> users,
) async {
  await (db.delete(db.todos)..where((t) => t.id.like('probe-todo-%'))).go();
  await (db.delete(db.notes)..where((t) => t.id.like('probe-note-%'))).go();
  for (final user in users) {
    await search.clear(userId: user);
  }
}

// ---------------------------------------------------------------------------
// P32
// ---------------------------------------------------------------------------

/// P32 (QA N22, proposal CF-1): a conflict whose two versions are the same
/// settles itself. Another device ticks a todo, and this device — its
/// conflicts put before the user, like the app's — ticks it too, on the
/// version before: the `409` is answered without a question and without a
/// forced PUT, and the row is the server's. The control: the two devices
/// give it different titles, and that is asked.
Future<ScenarioOutcome> sameEditOnBothSidesSettles(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final dialogs = <Conflict>[];
  final resolved = <String>[];
  final engine = _engineOn(
    ctx.db,
    _transport(ctx, client),
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      conflictResolver: (conflict) async {
        dialogs.add(conflict);
        return const DeferResolution();
      },
    ),
  );
  final subscription = engine.events.listen((event) {
    if (event is ConflictResolvedEvent) resolved.add('$event');
  });

  var from = 0;
  var answeredFrom = 0;
  int putsOf(String id, {required bool forced}) => [
    for (final r in client.requests.skip(from))
      if (r.method == 'PUT' &&
          r.url.path.endsWith('/$_kind/$id') &&
          (r.headers['X-Force-Update'] == 'true') == forced)
        r,
  ].length;

  try {
    // The same tick on both sides.
    final same = await _createAndSync(ctx, engine, title: 'Ticked twice');
    await _changeOnServer(ctx, same.id, {'completed': true});
    from = client.requests.length;
    answeredFrom = client.responses.length;
    await _writerOn(ctx.db).replaceAndEnqueue(
      same.copyWith(completed: true, updatedAt: DateTime.now().toUtc()),
      baseUpdatedAt: same.updatedAt,
      changedFields: {'completed'},
    );
    final settled = await engine.sync(
      pushKinds: const {_kind},
      pullKinds: const {},
    );
    await _eventsDelivered();
    final askedSame = dialogs.length;
    final local = await _todoIn(ctx.db, same.id);
    final server = await _serverTodo(ctx, same.id);
    final serverVersion = DateTime.parse(server['updated_at'] as String);
    final waiting = await engine.getOutboxEntries(ids: {same.id});

    final sameForced = putsOf(same.id, forced: true);
    final samePuts = putsOf(same.id, forced: false);

    // The control: different titles.
    final differ = await _createAndSync(ctx, engine, title: 'Named twice');
    await _changeOnServer(ctx, differ.id, {'title': 'Named there'});
    await _editLikeTheApp(ctx.db, differ.id, title: 'Named here');
    await engine.sync(pushKinds: const {_kind}, pullKinds: const {});
    final askedDiffer = dialogs.length - askedSame;

    final evidence =
        'Ticked on both sides: ${settled.conflicts} conflict(s), '
        '${settled.conflictsResolved} settled; dialogs $askedSame; PUT '
        '$samePuts (answered '
        '${[for (final r in client.responses.skip(answeredFrom))
          if (r.url.path.endsWith(same.id)) r.status].join(', ')}), '
        'forced PUTs $sameForced; ${waiting.length} '
        'op(s) left; the row: completed ${local?.completed}, its version the '
        'server\'s: ${local?.updatedAt.isAtSameMomentAs(serverVersion)}; '
        '${resolved.isEmpty ? 'no ConflictResolved' : resolved.first}. '
        'Named differently: dialogs $askedDiffer.';

    if (settled.conflicts == 1 &&
        settled.conflictsResolved == 1 &&
        askedSame == 0 &&
        samePuts == 1 &&
        sameForced == 0 &&
        waiting.isEmpty &&
        local != null &&
        local.completed &&
        local.updatedAt.isAtSameMomentAs(serverVersion) &&
        askedDiffer == 1) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A conflict with nothing to decide was put before the user or forced, '
      'or a real one was not asked. $evidence',
    );
  } finally {
    await subscription.cancel();
    engine.dispose();
    client.close();
  }
}

/// Another device changes [fields] of the todo [id] on the server: the row
/// as the server has it, with those fields, written back without a base.
Future<void> _changeOnServer(
  ScenarioContext ctx,
  String id,
  Map<String, Object?> fields,
) async {
  final row = await _serverTodo(ctx, id);
  final response = await ctx.put(
    Uri.parse('${ctx.backendUrl}/$_kind/$id'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode({
      for (final MapEntry(:key, :value) in row.entries)
        if (key != 'updated_at' && key != '_baseUpdatedAt') key: value,
      ...fields,
    }),
  );
  if (response.statusCode >= 300) {
    throw StateError('changing a todo failed: ${response.statusCode}');
  }
}

// ---------------------------------------------------------------------------
// P33
// ---------------------------------------------------------------------------

/// P33: the edits one kind has waited with too long are given up alone —
/// `purgeOlderThan(threshold, kinds:)`, the labs round's W9 in one call. Old
/// label edits and old todo edits are queued, and a newer label edit: the
/// purge of the labels takes the old label edits and their metadata, in one
/// transaction of two statements that read the queue through `(kind, ts)`,
/// and leaves the todos and the newer label edit queued.
Future<ScenarioOutcome> oneKindsOldEditsGiveUpAlone(ScenarioContext ctx) async {
  final probe = StatementProbe();
  final db = ctx.openDatabase(_probeDatabase, interceptor: probe);
  final old = DateTime.utc(2026, 9, 20);
  final threshold = DateTime.utc(2026, 9, 25);
  UpsertOp op(String kind, String id, DateTime at) => UpsertOp(
    opId: 'probe-$kind-$id',
    kind: kind,
    id: id,
    localTimestamp: at,
    payloadJson: {'id': id},
  );

  try {
    await _wipe(db);
    // In this order: the queue's time never goes back.
    for (var i = 0; i < 3; i++) {
      await db.enqueue(op(FeatureKinds.labels, 'old-$i', old));
      await db.enqueue(op(_kind, 'old-$i', old));
    }
    await db.enqueue(op(FeatureKinds.labels, 'new', DateTime.utc(2026, 9, 29)));
    await db.recordOutboxFailures({
      for (final queued in await db.takeOutbox()) queued.opId: 'refused',
    }, countAttempts: false);

    probe.reset();
    final purged = await OutboxService(db)
        .purgeOlderThan(threshold, kinds: const {FeatureKinds.labels});
    final deletes = [
      for (final statement in probe.statements)
        if (statement.sql.startsWith('DELETE')) statement,
    ];
    final plans = [
      for (final statement in deletes)
        await queryPlanOf(db, statement.sql, statement.args),
    ];
    final throughKindTs = plans.every(
      (plan) =>
          plan.any((step) => step.contains('idx_sync_outbox_kind_ts')) &&
          !plan.any((step) => step.contains('TEMP B-TREE')),
    );
    final left = [for (final entry in await db.getOutboxEntries()) entry.opId];
    final meta =
        (await db
                .customSelect('SELECT COUNT(*) AS n FROM sync_outbox_meta')
                .getSingle())
            .read<int>('n');
    final labelsLeft = left.where((id) => id.contains('-labels-')).toList();
    final todosLeft = left.where((id) => id.contains('-$_kind-')).length;

    final evidence =
        'Queued: 3 old label edits, 3 old todo edits, 1 newer label edit. '
        'purgeOlderThan(kinds: {labels}) gave up $purged, in '
        '${probe.transactions} transaction(s) of ${deletes.length} '
        'statement(s), through (kind, ts): $throughKindTs; left: '
        '${labelsLeft.join(', ')} and $todosLeft todo edit(s); metadata rows '
        'left $meta.';

    if (purged == 3 &&
        probe.transactions == 1 &&
        deletes.length == 2 &&
        throughKindTs &&
        _listEquals(labelsLeft, ['probe-labels-new']) &&
        todosLeft == 3 &&
        meta == 4) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'Giving up on one kind\'s old edits took the others with it, left its '
      'metadata behind, or read the whole queue. $evidence',
    );
  } finally {
    await _wipe(db);
    await db.close();
  }
}

// ---------------------------------------------------------------------------
// P34
// ---------------------------------------------------------------------------

/// P34 (QA F11's root cause): a wake names the device that wrote the change.
/// The demo's backend puts the `X-Device-Id` of the write into its `changed`
/// frame, and the listener hands it to `onWakeEvent`: this device ("S")
/// writes a todo, another ("O") writes one a moment later — the first wake
/// is this device's own and needs no pull, the second is not. The app used
/// to tell its own writes by comparing versions. Needs the demo's backend:
/// the one in memory has no WebSocket feed.
Future<ScenarioOutcome> wakeNamesItsWriter(ScenarioContext ctx) async {
  final backend = Uri.parse(ctx.backendUrl);
  const self = 'probe-S';
  const other = 'probe-O';
  final frames = <Map<String, Object?>>[];
  final events = <WakeEvent>[];
  var caughtUp = false;
  final channel = WebSocketWakeChannel(
    url: backend.replace(
      scheme: backend.scheme == 'https' ? 'wss' : 'ws',
      path: '/ws',
    ),
    parse: (message) {
      final frame = jsonDecode(message! as String) as Map<String, Object?>;
      final kind = frame['kind'];
      if (frame['type'] != 'changed' || kind is! String) return null;
      frames.add(frame);
      return WakeMessage(
        kind,
        id: frame['id'] as String?,
        device: frame['device'] as String?,
      );
    },
    authProvider: () async =>
        WebSocketAuth(query: {'token': ctx.token}, headers: ctx.authorization),
  );
  final listener = SocketWakeListener<SyncDatabaseMixin>.channel(
    channel: channel,
    onWakeEvent: (event) async => events.add(event),
    catchUp: () async => caughtUp = true,
    debounce: const Duration(milliseconds: 50),
  );

  Future<void> write(String id, String device) async {
    final response = await ctx.put(
      Uri.parse('${ctx.backendUrl}/$_kind/$id'),
      headers: {
        ...ctx.authorization,
        'Content-Type': 'application/json',
        'X-Device-Id': device,
      },
      body: jsonEncode({
        'id': id,
        'title': 'Written on $device',
        'completed': false,
        'priority': 3,
      }),
    );
    if (response.statusCode >= 300) {
      throw StateError('writing a todo failed: ${response.statusCode}');
    }
  }

  try {
    await listener.start();
    final connected = await _until(
      () => caughtUp && listener.status.value.state == WakeLinkState.connected,
      timeout: const Duration(seconds: 10),
    );
    final mine = 'scenario-${_uuid.v4()}';
    final theirs = 'scenario-${_uuid.v4()}';
    await write(mine, self);
    await _until(() => events.isNotEmpty);
    await write(theirs, other);
    await _until(() => events.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    String told(WakeEvent event) =>
        '${event.kind} ${event.id == mine
            ? 'mine'
            : event.id == theirs
            ? 'theirs'
            : event.id} by ${event.device}: '
        '${event.onlyFrom(self) ? 'own write, no pull' : 'pull'}';
    final evidence =
        'Connected: $connected. Frames: '
        '${[for (final frame in frames) '${frame['kind']}/${frame['id'] == mine ? 'mine' : 'theirs'} device ${frame['device']}'].join(', ')}. '
        'Wake events: ${events.map(told).join(' | ')}.';

    if (connected &&
        events.length == 2 &&
        events[0].id == mine &&
        events[0].onlyFrom(self) &&
        events[1].id == theirs &&
        events[1].device == other &&
        !events[1].onlyFrom(self)) {
      return ScenarioOutcome.pass(evidence);
    }
    return ScenarioOutcome.fail(
      'A wake did not name the device that wrote the change, so this '
      'device\'s own write could not be told from another\'s. $evidence',
    );
  } finally {
    await listener.dispose();
    await channel.dispose();
  }
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Empties what the probes write, like `wipeScenarioDatabase`.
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
  AuthTokenProvider? token,
  AuthTokenProvider? refreshToken,
  bool sendIfMatch = false,
}) => RestTransport(
  base: Uri.parse(ctx.backendUrl),
  token: token ?? ctx.bearer,
  refreshToken: refreshToken,
  sendIfMatch: sendIfMatch,
  client: client,
  // Scenarios must fail fast and deterministically: no retries.
  maxRetries: 0,
  backoffMin: const Duration(milliseconds: 1),
  requestTimeout: const Duration(seconds: 30),
);

SyncEngine<AppDatabase> _engineOn(
  AppDatabase db,
  TransportAdapter transport, {
  SyncConfig config = const SyncConfig(),
  Map<String, TableConflictConfig>? tableConflictConfigs,
}) => SyncEngine<AppDatabase>(
  db: db,
  transport: transport,
  tables: [todoSyncTable(db)],
  config: config,
  tableConflictConfigs: tableConflictConfigs,
);

/// An engine of the scenario's own on its scratch database.
SyncEngine<AppDatabase> _engine(
  ScenarioContext ctx,
  http.Client client, {
  SyncConfig config = const SyncConfig(),
}) => _engineOn(ctx.db, _transport(ctx, client), config: config);

SyncEntityWriter<Todo, AppDatabase> _writerOn(AppDatabase db) =>
    SyncWriter<AppDatabase>(db).forTable(todoSyncTable(db));

SyncEntityWriter<Todo, AppDatabase> _writer(AppDatabase db) => _writerOn(db);

/// Queues [count] new todos the way the app writes them; returns their ids.
Future<List<String>> _queueNew(
  AppDatabase db,
  int count, {
  required String title,
}) async {
  final ids = <String>[];
  for (var i = 0; i < count; i++) {
    final now = DateTime.now().toUtc();
    final todo = Todo(
      id: 'scenario-${_uuid.v4()}',
      title: '$title ${i + 1}',
      updatedAt: now,
    );
    await _writerOn(db).insertAndEnqueue(todo, localTimestamp: now);
    ids.add(todo.id);
  }
  return ids;
}

/// Creates a todo locally, pushes it, and returns the synced local row,
/// which carries the server's `updated_at`.
Future<Todo> _createAndSyncOn(
  AppDatabase db,
  SyncEngine<AppDatabase> engine, {
  required String title,
}) async {
  final id = (await _queueNew(db, 1, title: title)).single;
  await engine.sync();
  return (await _todoIn(db, id))!;
}

Future<Todo> _createAndSync(
  ScenarioContext ctx,
  SyncEngine<AppDatabase> engine, {
  required String title,
}) => _createAndSyncOn(ctx.db, engine, title: title);

/// Edits the way `TodoRepository.update` does: the row stamped with "now",
/// based on the version that was edited — [base], or the row as it is.
Future<void> _editLikeTheApp(
  AppDatabase db,
  String id, {
  required String title,
  Todo? base,
}) async {
  final before = (await _todoIn(db, id))!;
  await _writerOn(db).replaceAndEnqueue(
    before.copyWith(title: title, updatedAt: DateTime.now().toUtc()),
    baseUpdatedAt: (base ?? before).updatedAt,
    changedFields: {'title'},
  );
}

/// Changes the priority of [id] the way `TodoRepository.update` does: the
/// row stamped with "now", based on the version the row has.
Future<void> _editPriorityLikeTheApp(
  AppDatabase db,
  String id, {
  required int priority,
}) async {
  final before = (await _todoIn(db, id))!;
  await _writerOn(db).replaceAndEnqueue(
    before.copyWith(priority: priority, updatedAt: DateTime.now().toUtc()),
    baseUpdatedAt: before.updatedAt,
    changedFields: {'priority'},
  );
}

/// The upserts queued for the row [id], oldest first, with the title each
/// carries.
Future<List<({String opId, String? title})>> _queuedOf(
  AppDatabase db,
  String id,
) async => [
  for (final op in await db.takeOutbox(limit: 1000))
    if (op.id == id) (opId: op.opId, title: _titleOf(op)),
];

Future<Todo?> _todoIn(AppDatabase db, String id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingleOrNull();

/// Whether the app shows the todo [id]: it is there and not deleted, here
/// or on the server.
Future<bool> _shown(AppDatabase db, String id) async =>
    (await (db.select(db.todos)..where(
              (t) =>
                  t.id.equals(id) &
                  t.deletedAt.isNull() &
                  t.deletedAtLocal.isNull(),
            ))
            .get())
        .isNotEmpty;

/// Writes [count] todos on the server, as another device of the scenario's
/// user would — a few milliseconds apart, so that no two share a version:
/// rows that do, at the end of a page, are P19's subject, not the concern of
/// the probes that count pages.
Future<void> _putOnServer(
  ScenarioContext ctx,
  int count, {
  required String title,
}) async {
  for (var i = 0; i < count; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 2));
    await _putOneOnServer(ctx, 'scenario-${_uuid.v4()}', '$title ${i + 1}');
  }
}

/// Writes the todo [id] on the server, as another device would.
Future<void> _putOneOnServer(
  ScenarioContext ctx,
  String id,
  String title,
) async {
  final response = await ctx.put(
    Uri.parse('${ctx.backendUrl}/$_kind/$id'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode({
      'id': id,
      'title': title,
      'completed': false,
      'priority': 3,
    }),
  );
  if (response.statusCode >= 300) {
    throw StateError('writing a todo failed: ${response.statusCode}');
  }
}

/// Another device changes the priority of [id] on the server, which moves
/// its version.
Future<void> _prioritizeOnServer(
  ScenarioContext ctx,
  String id, {
  required int priority,
}) => _simulate(ctx, 'prioritize', {'id': id, 'priority': priority});

Future<Map<String, dynamic>> _serverTodo(ScenarioContext ctx, String id) async {
  final response = await ctx.get(
    Uri.parse('${ctx.backendUrl}/$_kind/$id'),
    headers: ctx.authorization,
  );
  return jsonDecode(response.body) as Map<String, dynamic>;
}

/// Arms one of the backend's `POST /simulate/<what>` switches for the
/// scenario's user.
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

/// The list requests of `todos` since request [from].
int _lists(RecordingClient client, int from) => [
  for (final request in client.requests.skip(from))
    if (request.method == 'GET' && request.url.path.endsWith('/$_kind'))
      request,
].length;

bool _writesTodos(String sql) => sql.contains('"todos"');

bool _writesCursor(String sql) => sql.contains('sync_cursors');

/// The writes [probe] saw outside a transaction, for the evidence.
String _outside(StatementProbe probe) {
  if (probe.writesOutside.isEmpty) return '';
  final kinds = {for (final sql in probe.writesOutside) _headOf(sql)};
  return ' (${kinds.join('; ')})';
}

/// The first words of [sql], up to the table it names.
String _headOf(String sql) =>
    sql.trim().split(RegExp(r'\s+')).take(3).join(' ');

/// The name of [error]'s type as it reads in a message — not
/// `runtimeType`, which is minified on the web.
String _nameOf(Object error) =>
    error is SyncException ? error.exceptionName : 'an error';

/// Returns once every event emitted so far has reached its listeners.
///
/// The engine's events stream is a broadcast one: an event is delivered a
/// few microtasks after it is emitted, so `sync()` may return before its
/// listeners have heard the run's last events. A timer runs only once the
/// microtasks are done.
Future<void> _eventsDelivered() => Future<void>.delayed(Duration.zero);

/// Waits until [condition] holds; false when [timeout] runs out first.
Future<bool> _until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return true;
}

/// Waits until [count] has not changed for [quiet], at most [timeout]: what
/// a stream had to say about the writes before has been said.
Future<void> _settled(
  int Function() count, {
  Duration quiet = const Duration(milliseconds: 150),
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  var last = count();
  var since = DateTime.now();
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final now = count();
    if (now != last) {
      last = now;
      since = DateTime.now();
    } else if (DateTime.now().difference(since) >= quiet) {
      return;
    }
  }
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
