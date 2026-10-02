import 'dart:async';
import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/client/conformance_database.dart';
import 'package:offline_first_sync_conformance/src/client/conformance_database.drift.dart';
import 'package:offline_first_sync_conformance/src/client/recording_client.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

/// `client.*`: the real client — RestTransport and SyncEngine of this
/// repository, an in-memory drift database with the kit's generic table.
const clientChecks = <Check>[
  Check(
    id: 'client.push',
    group: 'client',
    layer: Layer.client,
    title: 'SyncEngine pushes new rows and takes the server\'s versions',
    contract:
        'Always return the saved record from a successful write: the client '
        're-bases its queued edits of that record onto the returned '
        '`updated_at`.',
    section: 'Push: Creating/Updating a Single Entity',
    why: 'What a device writes does not reach the server.',
    tier: Tier.nothingSyncs,
    run: _push,
  ),
  Check(
    id: 'client.conflict',
    group: 'client',
    layer: Layer.client,
    title: 'A conflict with another device\'s write is resolved',
    contract:
        '`clientWins` — Retries push with `X-Force-Update: true` … A force '
        'push is a request of its own, with its own `X-Idempotency-Key`.',
    section: 'Server-Side Conflicts — What Happens After a 409 on the Client',
    why:
        'An edit made on two devices is lost on one of them without a '
        'conflict, or never resolved.',
    tier: Tier.dataLoss,
    run: _conflict,
  ),
  Check(
    id: 'client.tombstone',
    group: 'client',
    layer: Layer.client,
    title: 'Another device\'s delete reaches the client as a tombstone',
    contract:
        'A record with `deleted_at != null` is a **tombstone**. The client '
        'stores it like any other record — `deleted_at` included.',
    section: 'Soft Delete — Client-Side Handling',
    why: 'A record deleted elsewhere stays on this device for good.',
    tier: Tier.dataLoss,
    run: _tombstone,
  ),
  Check(
    id: 'client.paged-pull',
    group: 'client',
    layer: Layer.client,
    title: '25 rows another device wrote, pulled 7 a page: all arrive',
    contract:
        'The client stores the page and moves its cursor to the page\'s last '
        'record … It stops after a page with fewer than `limit` records and '
        'no `nextPageToken`.',
    section: 'Pagination — How the Client Pages Through a Kind',
    why: 'Rows another device wrote never reach this one.',
    tier: Tier.nothingSyncs,
    run: _pagedPull,
  ),
  Check(
    id: 'client.batch-push',
    group: 'client',
    layer: Layer.client,
    title: 'enableBatch: 25 rows pushed in POST /batch requests of 10',
    contract:
        'With `enableBatch: true` the client groups operations into batch '
        'requests of `batchSize` items.',
    section: 'Batch Push — Client Configuration',
    why: 'An app with RestTransport(enableBatch: true) pushes nothing.',
    tier: Tier.stuck,
    run: _batchPush,
  ),
  Check(
    id: 'client.full-resync',
    group: 'client',
    layer: Layer.client,
    title: 'A full resync leaves the rows as the server has them',
    contract:
        'The periodic full resync (`fullResyncInterval`, default 7 days) runs '
        'with `clearData: false` … resets the cursors, and the pull upserts '
        'the server\'s rows on top.',
    section: 'Soft Delete — Hard Delete vs Soft Delete',
    why:
        'The weekly full resync fails, or leaves rows that differ from the '
        'server\'s.',
    tier: Tier.dataLoss,
    run: _fullResync,
  ),
];

/// An engine and its database, for one check.
final class _Rig {
  _Rig._(this.ctx, this.db, this.table, this.engine);

  /// A fresh in-memory database and an engine on it whose cursor stands on
  /// [anchor] — the client has everything up to it — and whose full resync
  /// is not due: only what the check writes after [anchor] is pulled.
  static Future<_Rig> open(
    CheckContext ctx, {
    required Version anchor,
    bool batch = false,
    int pageSize = 50,
  }) async {
    final db = ConformanceDatabase.memory();
    final table = conformanceTable(
      db,
      kind: ctx.options.kind,
      fields: ctx.fixtures.sample.keys.toSet(),
    );
    final transport = RestTransport(
      base: ctx.options.baseUrl,
      token: () async => ctx.options.authorization,
      client: RecordingClient(ctx.client, ctx.wire, device: ctx.options.device),
      backoffMin: const Duration(milliseconds: 200),
      backoffMax: const Duration(seconds: 2),
      maxRetries: 1,
      enableBatch: batch,
      batchSize: 10,
      requestTimeout: ctx.options.requestTimeout,
    );
    final engine = SyncEngine<ConformanceDatabase>(
      db: db,
      transport: transport,
      tables: [table],
      config: SyncConfig(
        pageSize: pageSize,
        conflictStrategy: ConflictStrategy.clientWins,
        fullResyncInterval: const Duration(days: 36500),
        maxConflictRetries: 1,
        conflictRetryDelay: Duration.zero,
      ),
    );
    final rig = _Rig._(ctx, db, table, engine);
    rig._events = engine.events.listen(rig.events.add);
    await engine.cursors.setLastFullResync(DateTime.now().toUtc());
    await engine.cursors.set(
      ctx.options.kind,
      Cursor(ts: anchor.at, lastId: anchor.id),
    );
    return rig;
  }

  final CheckContext ctx;
  final ConformanceDatabase db;
  final SyncableTable<ConformanceRecord> table;
  final SyncEngine<ConformanceDatabase> engine;
  final List<SyncEvent> events = [];
  StreamSubscription<SyncEvent>? _events;

  String get kind => ctx.options.kind;

  SyncEntityWriter<ConformanceRecord, ConformanceDatabase> get writer =>
      db.syncWriter().forTable(table);

  /// A row as the app makes one: [fields], and a version of its own until
  /// the server gives it one.
  ConformanceRecord newRow(String id, Map<String, Object?> fields) =>
      ConformanceRecord(
        id: id,
        data: jsonEncode(fields),
        updatedAt: DateTime.now().toUtc(),
      );

  Future<ConformanceRecord?> row(String id) => (db.select(
    db.conformanceRecords,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<SyncRunResult> pull() =>
      engine.syncRun(pushKinds: const {}, pullKinds: {kind});

  Future<SyncRunResult> push() =>
      engine.syncRun(pushKinds: {kind}, pullKinds: const {});

  Future<void> close() async {
    await _events?.cancel();
    engine.dispose();
    await db.close();
  }
}

/// What a run said, for the evidence.
String _said(SyncRunResult run) =>
    'pushed ${run.push.pushed}, pulled ${run.pull.pulled}, conflicts '
    '${run.push.conflicts} (${run.push.conflictsResolved} resolved), errors '
    '${run.stats.errors}'
    '${run.firstError == null ? '' : ' — first: ${run.firstError!.message}'}';

/// The engine's requests while [run] ran — between [from] and [to] in the
/// run's exchanges — the first one [where] picks (the last when it picks
/// none): the request a FAIL's curl repeats.
Exchange? _engineRequest(
  CheckContext ctx,
  int from,
  int to, {
  bool Function(Exchange exchange)? where,
}) {
  final made = ctx.wire.exchanges.sublist(from, to);
  if (made.isEmpty) return null;
  for (final exchange in made) {
    if (where == null || where(exchange)) return exchange;
  }
  return made.last;
}

Future<Verdict> _push(CheckContext ctx) async {
  final start = await anchor(ctx);
  final rig = await _Rig.open(ctx, anchor: start);
  try {
    final ids = [for (var i = 0; i < 3; i++) ctx.fixtures.newId('client-push')];
    for (final id in ids) {
      await rig.writer.insertAndEnqueue(rig.newRow(id, ctx.fixtures.body()));
    }
    final from = ctx.wire.exchanges.length;
    final run = await rig.push();
    final pushed = _engineRequest(
      ctx,
      from,
      ctx.wire.exchanges.length,
      where: (e) => e.method == 'PUT',
    );
    final wrong = <String>[];
    if (run.push.pushed != ids.length || run.hadErrors) {
      wrong.add('syncRun() ${_said(run)}');
    }
    final server = await walk(
      ctx,
      since: start.at,
      afterId: start.id,
      limit: 100,
      maxPages: 20,
      enough: (walk) => ids.every(walk.counts.containsKey),
    );
    for (final id in ids) {
      final record = server.last(id);
      final local = await rig.row(id);
      if (record == null) {
        wrong.add('the server has no $id');
        continue;
      }
      final version = parsedTimestamp(rawUpdatedAtOf(record));
      if (!sameInstant(local?.updatedAt, version)) {
        wrong.add(
          'the local row $id is at ${local == null ? 'nothing' : clientForm(local.updatedAt)}, '
          'the server\'s at ${jsonEncode(rawUpdatedAtOf(record))}: the push '
          'answer did not give it the server\'s version',
        );
      }
    }
    if (wrong.isNotEmpty) {
      return Verdict.fail('${wrong.join('; ')}.', decisive: pushed);
    }
    return Verdict.pass(
      '3 rows written with insertAndEnqueue; syncRun() ${_said(run)}. The '
      'server has each, and each local row carries the server\'s version.',
    );
  } finally {
    await rig.close();
  }
}

Future<Verdict> _conflict(CheckContext ctx) async {
  final start = await anchor(ctx);
  final rig = await _Rig.open(ctx, anchor: start);
  final fixtures = ctx.fixtures;
  final field = fixtures.variedField;
  try {
    final id = fixtures.newId('client-conflict');
    await rig.writer.insertAndEnqueue(rig.newRow(id, fixtures.body()));
    final first = await rig.engine.syncRun();
    final synced = await rig.row(id);
    if (synced == null || first.hadErrors) {
      throw SetupFailure('the first sync ${_said(first)}');
    }
    // Another device changes the row on the server.
    const theirs = 2000001;
    final other = await ctx.wire.put(
      id,
      {
        'id': id,
        ...fixtures.body(theirs),
        '_baseUpdatedAt': clientForm(synced.updatedAt),
      },
      key: fixtures.key(),
      deviceId: '${ctx.options.device}-other',
    );
    if (!other.ok) {
      throw SetupFailure(
        'another device\'s write answered ${other.statusLine}',
        other,
      );
    }
    // This device changes it too, based on the version it has.
    const mine = 2000002;
    await rig.writer.replaceAndEnqueue(
      rig.newRow(id, fixtures.body(mine)),
      baseUpdatedAt: synced.updatedAt,
    );
    final from = ctx.wire.exchanges.length;
    final run = await rig.engine.syncRun();
    final stalePush = _engineRequest(
      ctx,
      from,
      ctx.wire.exchanges.length,
      where: (e) =>
          e.method == 'PUT' && !e.requestHeaders.containsKey('X-Force-Update'),
    );
    final server = await find(
      ctx,
      id,
      from:
          parsedTimestamp(rawUpdatedAtOf(Version.from(other)?.record ?? {})) ??
          start.at,
    );
    final local = await rig.row(id);
    final wrong = <String>[];
    if (run.push.conflicts == 0) {
      wrong.add(
        'the push met no conflict: the server took a write based on a '
        'version it no longer had (upsert.stale-base)',
      );
    } else if (run.push.conflictsResolved == 0) {
      wrong.add('the conflict was not resolved');
    }
    if (run.hadErrors) wrong.add('syncRun() ${_said(run)}');
    if (field != null &&
        jsonEncode(server?[field]) != jsonEncode(fixtures.markOf(mine))) {
      wrong.add(
        'the server holds ${valueOf(server, field)} in $field, not this '
        'device\'s ${jsonEncode(fixtures.markOf(mine))}',
      );
    }
    if (server != null &&
        !sameInstant(
          local?.updatedAt,
          parsedTimestamp(rawUpdatedAtOf(server)),
        )) {
      wrong.add(
        'the local row is at ${local == null ? 'nothing' : clientForm(local.updatedAt)}, '
        'the server\'s at ${jsonEncode(rawUpdatedAtOf(server))}',
      );
    }
    if (wrong.isNotEmpty) {
      return Verdict.fail(
        'Another device changed the row, this one too (clientWins): '
        '${wrong.join('; ')}.',
        decisive: stalePush,
      );
    }
    return Verdict.pass(
      'Another device changed the row on the server, this device changed it '
      'too; syncRun() ${_said(run)} — the 409, then the force push. The '
      'server holds this device\'s change, and the local row its version.',
    );
  } finally {
    await rig.close();
  }
}

Future<Verdict> _tombstone(CheckContext ctx) async {
  final start = await anchor(ctx);
  final rig = await _Rig.open(ctx, anchor: start);
  try {
    final version = await ctx.fixtures.create('client-tombstone');
    final first = await rig.pull();
    if (await rig.row(version.id) == null) {
      throw SetupFailure(
        'the pull did not bring the row another device wrote '
        '(${_said(first)})',
      );
    }
    final delete = await ctx.wire.delete(
      version.id,
      base: version.base,
      key: ctx.fixtures.key(),
      deviceId: '${ctx.options.device}-other',
    );
    if (!delete.ok) {
      throw SetupFailure('the DELETE answered ${delete.statusLine}', delete);
    }
    rig.events.clear();
    final from = ctx.wire.exchanges.length;
    final run = await rig.pull();
    final page = _engineRequest(ctx, from, ctx.wire.exchanges.length);
    final local = await rig.row(version.id);
    final deletes = rig.events.whereType<CacheUpdateEvent>().fold(
      0,
      (sum, event) => sum + event.deletes,
    );
    if (local?.deletedAt != null && deletes > 0) {
      return Verdict.pass(
        'Another device deleted a row this device had; the next pull '
        '(${_said(run)}) stored the tombstone: deleted_at '
        '${clientForm(local!.deletedAt!)}, CacheUpdateEvent.deletes $deletes.',
      );
    }
    return Verdict.fail(
      'Another device deleted a row this device had; the next pull '
      '(${_said(run)}) ${local == null ? 'left no row' : 'left the row '
                'without deleted_at'}: the device keeps showing it.',
      decisive: page,
    );
  } finally {
    await rig.close();
  }
}

Future<Verdict> _pagedPull(CheckContext ctx) async {
  const rows = 25;
  const pageSize = 7;
  final start = await anchor(ctx);
  final written = <Version>[];
  for (var from = 0; from < rows; from += 5) {
    written.addAll(
      await Future.wait([
        for (var i = from; i < from + 5 && i < rows; i++)
          ctx.fixtures.create('client-page'),
      ]),
    );
  }
  final rig = await _Rig.open(ctx, anchor: start, pageSize: pageSize);
  try {
    final from = ctx.wire.exchanges.length;
    final run = await rig.pull();
    final lastPage = _engineRequest(ctx, from, ctx.wire.exchanges.length);
    final pages = rig.events.whereType<PullPageProcessedEvent>().length;
    final missing = <String>[];
    for (final version in written) {
      final local = await rig.row(version.id);
      if (!sameInstant(local?.updatedAt, version.at)) missing.add(version.id);
    }
    final evidence =
        '$rows rows another device wrote, pulled $pageSize a page: ${_said(run)}, '
        '$pages page(s).';
    if (missing.isEmpty && !run.hadErrors) {
      return Verdict.pass('$evidence Every row is here, at its version.');
    }
    return Verdict.fail(
      '$evidence${missing.isEmpty ? '' : ' Not here (or not at the version '
                'written): ${missing.join(', ')}.'}',
      decisive: lastPage,
    );
  } finally {
    await rig.close();
  }
}

Future<Verdict> _batchPush(CheckContext ctx) async {
  // An answer the client cannot read is this check's to show: the push
  // fails. No endpoint, or a kind it does not take, is nothing to check.
  if (const {
    BatchSupport.noEndpoint,
    BatchSupport.kindNotServed,
  }.contains(await ctx.batchSupport())) {
    return Verdict.skip(
      (await ctx.batchSkipReason())!,
      decisive: ctx.batchProbe,
    );
  }
  const rows = 25;
  final start = await anchor(ctx);
  final rig = await _Rig.open(ctx, anchor: start, batch: true);
  try {
    final ids = [
      for (var i = 0; i < rows; i++) ctx.fixtures.newId('client-batch'),
    ];
    for (final id in ids) {
      await rig.writer.insertAndEnqueue(rig.newRow(id, ctx.fixtures.body()));
    }
    final from = ctx.wire.exchanges.length;
    final run = await rig.push();
    final to = ctx.wire.exchanges.length;
    final batches = ctx.wire.exchanges
        .sublist(from, to)
        .where((e) => e.method == 'POST' && e.url.path.endsWith('/batch'))
        .length;
    final firstBatch = _engineRequest(
      ctx,
      from,
      to,
      where: (e) => e.method == 'POST',
    );
    final server = await walk(
      ctx,
      since: start.at,
      afterId: start.id,
      limit: 100,
      maxPages: 20,
      enough: (walk) => ids.every(walk.counts.containsKey),
    );
    final missing = [
      for (final id in ids)
        if (server.last(id) == null) id,
    ];
    final evidence =
        '$rows rows, RestTransport(enableBatch: true, batchSize: 10): '
        '${_said(run)}, in $batches POST /batch request(s).';
    if (run.push.pushed == rows && !run.hadErrors && missing.isEmpty) {
      return Verdict.pass('$evidence The server has every one.');
    }
    return Verdict.fail(
      '$evidence${missing.isEmpty ? '' : ' The server lacks '
                '${missing.length}: ${missing.take(5).join(', ')}.'}',
      decisive: firstBatch,
    );
  } finally {
    await rig.close();
  }
}

Future<Verdict> _fullResync(CheckContext ctx) async {
  final start = await anchor(ctx);
  final rig = await _Rig.open(ctx, anchor: start);
  try {
    final kept = await ctx.fixtures.create('client-resync');
    final changed = await ctx.fixtures.create('client-resync');
    final deleted = await ctx.fixtures.create('client-resync');
    final first = await rig.pull();
    if (first.hadErrors) throw SetupFailure('the first pull ${_said(first)}');
    final latest = await newer(ctx, changed);
    final delete = await ctx.wire.delete(
      deleted.id,
      base: deleted.base,
      key: ctx.fixtures.key(),
    );
    if (!delete.ok) {
      throw SetupFailure('the DELETE answered ${delete.statusLine}', delete);
    }
    final from = ctx.wire.exchanges.length;
    final run = await rig.engine.fullResyncRun();
    final lastPage = _engineRequest(ctx, from, ctx.wire.exchanges.length);
    final wrong = <String>[];
    if (run.hadErrors) wrong.add('fullResyncRun() ${_said(run)}');
    for (final (version, what) in [
      (kept, 'the row nobody touched'),
      (latest, 'the row changed since'),
    ]) {
      final local = await rig.row(version.id);
      if (!sameInstant(local?.updatedAt, version.at)) {
        wrong.add(
          '$what (${version.id}) is at '
          '${local == null ? 'nothing' : clientForm(local.updatedAt)}, the '
          'server\'s at ${jsonEncode(version.raw)}',
        );
      }
    }
    final tombstone = await rig.row(deleted.id);
    if (tombstone?.deletedAt == null) {
      wrong.add(
        'the row deleted since (${deleted.id}) is '
        '${tombstone == null ? 'gone' : 'still there without deleted_at'}',
      );
    }
    if (wrong.isNotEmpty) {
      return Verdict.fail('${wrong.join('; ')}.', decisive: lastPage);
    }
    return Verdict.pass(
      'fullResyncRun() from the epoch: ${_said(run)} — every row of the kind. '
      'The rows are as the server has them: the untouched one, the changed '
      'one at its new version, the deleted one as a tombstone.',
    );
  } finally {
    await rig.close();
  }
}
