import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/data/readings_sync.dart';
import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// The device the table scenarios write as.
const _device = 'SCENARIO';

/// The device the scenarios' "another device" says it is.
const _other = 'OTHER';

/// The features of the Tables page's feature tables, each measured: the
/// relations of `checklists` and `checklist_items` (R1–R5), giving up on old
/// edits of `labels` (W9) and the transport of `readings` (T1–T3) — on a
/// scratch database, as a user made up for the run, against the demo's
/// backend. Every one prints what it counted, pass or fail.
final List<Scenario> tableScenarios = [
  const Scenario(
    id: 'R1',
    title: 'A pulled update of a checklist keeps its items',
    expectation:
        'With foreign keys on and items that cascade, the pull writes a '
        'checklist another device renamed over the row that is there — an '
        'upsert, the same rowid — and its three items stay. The same row '
        'written with INSERT OR REPLACE would have deleted them.',
    run: _pullKeepsChildren,
  ),
  const Scenario(
    id: 'R2',
    title: 'A composite key: the engine keys the row by its id column',
    expectation:
        'checklist_items is keyed on (checklist_id, position); the engine '
        'keys its operations on the id column (entityIdColumn). An edit here '
        'goes out under that id, and an edit elsewhere is pulled onto the '
        'row with the same two-column key — no second row.',
    run: _compositeKey,
  ),
  const Scenario(
    id: 'R3',
    title:
        "A checklist's delete tombstones its items, and a restore brings "
        'all back',
    expectation:
        'Another device deletes a checklist: one pull brings the tombstone '
        'of the checklist and of each of its items. Restored here and sent, '
        'they are upserts over the tombstones — no conflict — and the server '
        'has them all again.',
    run: _deleteCascades,
  ),
  const Scenario(
    id: 'R4',
    title: 'A first pull after many deletions shows the live rows alone',
    expectation:
        'Another device wrote 100 checklists and deleted 90. A device that '
        'pulls them for the first time stores exactly the 10 live ones: the '
        '90 tombstones of rows it never had delete nothing here, so they are '
        'neither stored nor counted as deletions.',
    run: _firstPullAfterDeletions,
  ),
  const Scenario(
    id: 'R5',
    title: 'A tombstone the server purged: the row stays until a full resync',
    expectation:
        'The server forgets the tombstones of a checklist another device '
        'deleted before this device pulls: the pull brings nothing, and the '
        'checklist stays here, live. A full resync that clears the tables '
        'is what removes it.',
    run: _purgedTombstone,
  ),
  const Scenario(
    id: 'W9',
    title: 'Giving up on the label edits that waited too long',
    expectation:
        'Of three label edits, the two queued a couple of minutes ago are '
        'given up — they leave the outbox, the labels keep them, the server '
        'never gets them — and the one queued just now stays; an old edit '
        'of another kind is not touched.',
    run: _giveUpOldEdits,
  ),
  const Scenario(
    id: 'T1',
    title: 'Twenty readings go out in one request, answered one by one',
    expectation:
        'With enableBatch the queued readings go out as one POST /batch; the '
        'server answers every operation on its own, so the two readings it '
        'refuses stay queued with their error and the eighteen others are '
        'stored.',
    run: _batchPush,
  ),
  const Scenario(
    id: 'T2',
    title: 'Sixty readings, batches of ten, two in flight at a time',
    expectation:
        'With batchSize 10 and pushConcurrency 2, sixty readings are six '
        'batch requests, never more than two in flight at once, and all '
        'sixty are stored.',
    run: _pushConcurrency,
  ),
  const Scenario(
    id: 'T3',
    title: 'A 429 with Retry-After: 2 is waited out as the server asked',
    expectation:
        'A batch answered 429 with Retry-After: 2 is sent again after two '
        "seconds — not after the transport's own backoff of 250 ms — and "
        'goes through; no reading is charged an attempt.',
    run: _retryAfter,
  ),
];

/// Empties every table the table scenarios write, and the sync's own.
Future<void> wipeTableScenarioDatabase(AppDatabase db) async {
  await db.transaction(() async {
    await db.delete(db.checklistItems).go();
    await db.delete(db.checklists).go();
    await db.delete(db.readings).go();
    await db.delete(db.labels).go();
  });
  await db.customStatement('DELETE FROM sync_outbox');
  await db.customStatement('DELETE FROM sync_outbox_meta');
  await db.customStatement('DELETE FROM sync_cursors');
}

// ---------------------------------------------------------------------------
// R1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _pullKeepsChildren(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _checklistEngine(ctx, client);
  final repository = _repository(ctx);
  try {
    final list = await repository.addChecklist('Packing', const [
      'Passport',
      'Charger',
      'Toothbrush',
    ], id: 'scenario-list-${_uuid.v4()}');
    await sync.sync();
    final foreignKeys = await _pragma(ctx.db, 'foreign_keys');
    final rowidBefore = await _rowid(ctx.db, list.id);
    final itemsBefore = await _items(ctx.db, list.id);

    await _simulate(ctx, 'edit', {
      'kind': FeatureKinds.checklists,
      'id': list.id,
      'fields': {'title': 'Packing for the trip'},
      'device': _other,
    });
    final pulled = await sync.sync(pushKinds: const {});
    final title = (await (ctx.db.select(
      ctx.db.checklists,
    )..where((c) => c.id.equals(list.id))).getSingle()).title;
    final rowidAfter = await _rowid(ctx.db, list.id);
    final itemsAfter = await _items(ctx.db, list.id);
    final afterReplace = await _itemsAfterReplace(ctx.db, list.id);

    final evidence =
        'PRAGMA foreign_keys $foreignKeys. The pull (${pulled.pulled} '
        'row(s)) stored “$title” over the checklist: rowid $rowidBefore '
        'before, $rowidAfter after; its items $itemsBefore → $itemsAfter. '
        'The same row written with INSERT OR REPLACE, in a transaction '
        'rolled back: $afterReplace of the $itemsBefore items left.';
    return foreignKeys == 1 &&
            title == 'Packing for the trip' &&
            rowidBefore == rowidAfter &&
            itemsBefore == 3 &&
            itemsAfter == 3 &&
            afterReplace == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The pull did not update the checklist in place, or its items '
            'went with it. $evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _compositeKey(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _checklistEngine(ctx, client);
  final repository = _repository(ctx);
  try {
    final table = checklistItemSyncTable(ctx.db);
    final keyColumns = [
      for (final column in ctx.db.checklistItems.$primaryKey) column.name,
    ];
    final entityColumn = table.entityIdColumn?.name;

    final list = await repository.addChecklist('Groceries', const [
      'Bread',
      'Olives',
    ], id: 'scenario-list-${_uuid.v4()}');
    await sync.sync();
    final second = ChecklistItem.idFor(list.id, 2);
    final first = ChecklistItem.idFor(list.id, 1);

    final item = await (ctx.db.select(
      ctx.db.checklistItems,
    )..where((i) => i.id.equals(second))).getSingle();
    await repository.toggleItem(item);
    final queued = await ctx.db.outbox.getEntries(
      kinds: const {FeatureKinds.checklistItems},
    );
    await sync.sync(pullKinds: const {});
    final stored = await _serverRecord(
      ctx,
      FeatureKinds.checklistItems,
      second,
    );

    await _simulate(ctx, 'edit', {
      'kind': FeatureKinds.checklistItems,
      'id': first,
      'fields': {'done': true},
      'device': _other,
    });
    await sync.sync(pushKinds: const {});
    final rows = await (ctx.db.select(
      ctx.db.checklistItems,
    )..where((i) => i.checklistId.equals(list.id))).get();
    final firstRow = rows.where((row) => row.position == 1).singleOrNull;

    String short(Object? id) => '$id'.replaceFirst(list.id, '<list>');
    final evidence =
        'checklist_items is keyed on (${keyColumns.join(', ')}); the engine '
        'keys it on "$entityColumn". The edit of (<list>, 2) was queued as '
        '${[for (final entry in queued) '${entry.kind}/${short(entry.entityId)}'].join(', ')} '
        'and the server stored it under ${short(stored?['id'])} (done '
        '${stored?['done']}). The other device\'s tick of ${short(first)} '
        'was pulled onto the row keyed (<list>, ${firstRow?.position}), done '
        '${firstRow?.done}: ${rows.length} rows for the checklist, 2 before.';
    return keyColumns.join(',') == 'checklist_id,position' &&
            entityColumn == 'id' &&
            queued.length == 1 &&
            queued.single.entityId == second &&
            stored?['done'] == true &&
            rows.length == 2 &&
            firstRow?.done == true
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A row keyed on two columns was not found by its id, or came '
            'back twice. $evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _deleteCascades(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _checklistEngine(ctx, client);
  final repository = _repository(ctx);
  try {
    final list = await repository.addChecklist('Packing', const [
      'Passport',
      'Charger',
      'Toothbrush',
    ], id: 'scenario-list-${_uuid.v4()}');
    await sync.sync();

    final deleted = await ctx.delete(
      Uri.parse('${ctx.backendUrl}/checklists/${list.id}'),
      headers: {
        ...ctx.authorization,
        'X-Force-Delete': 'true',
        'X-Device-Id': _other,
      },
    );
    await sync.sync(pushKinds: const {});
    final tombstones = [
      ...await (ctx.db.select(
        ctx.db.checklists,
      )..where((c) => c.deletedAt.isNotNull())).get(),
      ...await (ctx.db.select(
        ctx.db.checklistItems,
      )..where((i) => i.deletedAt.isNotNull())).get(),
    ];
    final devices = {
      for (final row in tombstones)
        switch (row) {
          final Checklist c => c.deviceId,
          final ChecklistItem i => i.deviceId,
          _ => null,
        },
    };

    final restored = await (ctx.db.select(
      ctx.db.checklists,
    )..where((c) => c.id.equals(list.id))).getSingle();
    await repository.restoreChecklist(restored);
    final mark = client.responses.length;
    final stats = await sync.sync(pullKinds: const {});
    final answers = client.responses.skip(mark).map((r) => r.status).toList();
    final live = [
      for (final kind in [FeatureKinds.checklists, FeatureKinds.checklistItems])
        for (final id in [
          if (kind == FeatureKinds.checklists) list.id,
          if (kind == FeatureKinds.checklistItems)
            for (var p = 1; p <= 3; p++) ChecklistItem.idFor(list.id, p),
        ])
          if ((await _serverRecord(ctx, kind, id)) != null) '$kind/$id',
    ];

    final evidence =
        'The other device\'s delete answered ${deleted.statusCode}; one pull '
        'brought ${tombstones.length} tombstone(s) — the checklist and '
        '${tombstones.length - 1} item(s) — deleted by ${devices.join(', ')}. '
        'Restored here and sent: ${stats.pushed} upsert(s), answers '
        '$answers, conflicts ${stats.conflicts}; the server has '
        '${live.length} of the 4 live again.';
    return deleted.statusCode == 204 &&
            tombstones.length == 4 &&
            devices.length == 1 &&
            devices.single == _other &&
            stats.pushed == 4 &&
            stats.conflicts == 0 &&
            live.length == 4
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The delete did not reach the items, or the restore did not '
            'bring them back. $evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R4
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _firstPullAfterDeletions(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _checklistEngine(ctx, client);
  try {
    final prefix = 'r4-${_uuid.v4().substring(0, 6)}';
    await _simulate(ctx, 'seed', {
      'kind': FeatureKinds.checklists,
      'count': 100,
      'prefix': prefix,
      'device': _other,
    });
    for (var i = 11; i <= 100; i++) {
      final deleted = await ctx.delete(
        Uri.parse('${ctx.backendUrl}/checklists/$prefix-$i'),
        headers: {
          ...ctx.authorization,
          'X-Force-Delete': 'true',
          'X-Device-Id': _other,
        },
      );
      if (deleted.statusCode != 204) {
        return ScenarioOutcome.fail(
          'Inconclusive: the delete of $prefix-$i answered '
          '${deleted.statusCode}.',
        );
      }
    }

    final pulled = await sync.sync(pushKinds: const {});
    final rows = await ctx.db.select(ctx.db.checklists).get();
    final live = rows.where((c) => !c.isDeleted).length;
    final stored = rows.where((c) => c.deletedAt != null).length;

    final evidence =
        'Another device wrote 100 checklists and deleted 90. This device\'s '
        'first pull received ${pulled.pulled} rows: $live live, $stored '
        'tombstone(s) of rows it never had stored; a list shows $live.';
    // Package round B (SE-4): a tombstone of a row this device never had is
    // not stored (`CacheUpdateEvent.unknownDeletes`); this accepted 90
    // stored while it waited for that round.
    return pulled.pulled == 100 && live == 10 && stored == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A deleted checklist shows as live, a live one is missing, or a '
            'tombstone of a row this device never had was stored. $evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _purgedTombstone(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _checklistEngine(ctx, client);
  try {
    final list = await _repository(ctx).addChecklist('Packing', const [
      'Passport',
      'Charger',
    ], id: 'scenario-list-${_uuid.v4()}');
    await sync.sync();

    final deleted = await ctx.delete(
      Uri.parse('${ctx.backendUrl}/checklists/${list.id}'),
      headers: {
        ...ctx.authorization,
        'X-Force-Delete': 'true',
        'X-Device-Id': _other,
      },
    );
    final purged = await ctx.post(
      Uri.parse('${ctx.backendUrl}/simulate/purge_tombstones'),
      headers: {...ctx.authorization, 'Content-Type': 'application/json'},
      body: '{}',
    );
    final counts = (jsonDecode(purged.body) as Map)['purged'];

    final pulled = await sync.sync(pushKinds: const {});
    Future<int> liveHere() async => (await (ctx.db.select(
      ctx.db.checklists,
    )..where((c) => c.id.equals(list.id) & c.deletedAt.isNull())).get()).length;
    final zombie = await liveHere();
    final resync = await sync.fullResyncRun(clearData: true);
    final afterResync = await liveHere();
    final items = (await ctx.db.select(ctx.db.checklistItems).get()).length;

    final evidence =
        'The other device\'s delete answered ${deleted.statusCode}; the '
        'server purged the tombstones ($counts) before this device pulled. '
        'The pull brought ${pulled.pulled} row(s): the checklist is '
        '${zombie == 1 ? 'still here, live — nothing will ever say it went' : 'gone'}. '
        'A full resync with clearData (${resync.stats.pulled} row(s) read '
        'again): $afterResync checklist(s), $items item(s).';
    return deleted.statusCode == 204 &&
            pulled.pulled == 0 &&
            zombie == 1 &&
            afterResync == 0 &&
            items == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The purged delete did not behave as a lost tombstone does. '
            '$evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// W9
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _giveUpOldEdits(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: RestTransport(
      base: Uri.parse(ctx.backendUrl),
      token: ctx.bearer,
      client: _DeviceClient(client),
      maxRetries: 0,
      backoffMin: const Duration(milliseconds: 1),
    ),
    tables: [
      labelSyncTable(ctx.db),
      checklistSyncTable(ctx.db),
      checklistItemSyncTable(ctx.db),
    ],
    tableConflictConfigs: featureConflictConfigs,
  );
  try {
    final now = _repository(ctx);
    // This device's clock two minutes ago: what an edit made then queued.
    final before = FeatureRepository(
      ctx.db,
      userId: ctx.user,
      deviceId: _device,
      clock: () => DateTime.now().subtract(const Duration(minutes: 2)),
    );
    final a = await now.addLabel('Alpha');
    final b = await now.addLabel('Bravo');
    final c = await now.addLabel('Charlie');
    final list = await now.addChecklist('Packing', const ['Passport']);
    await sync.sync();

    await before.editLabel(a, colour: 'lime');
    await before.editLabel(b, note: 'written two minutes ago');
    await now.editLabel(c, colour: 'sky');
    await before.renameChecklist(list, 'Packing for the trip');
    final stale = await now.staleLabelEdits();
    final gone = await now.purgeLabelEdits();
    final left = await ctx.db.outbox.getEntries();
    final alpha = await (ctx.db.select(
      ctx.db.labels,
    )..where((l) => l.id.equals(a.id))).getSingle();
    final server = await _serverRecord(ctx, FeatureKinds.labels, a.id);

    String what(StaleEdit edit) =>
        '“${edit.name}”: ${edit.entry.changedFields?.join(', ') ?? 'every field'}';
    final evidence =
        '3 label edits queued — 2 two minutes ago, 1 just now — and a '
        'checklist rename two minutes ago. Given up: $gone '
        '(${stale.map(what).join('; ')}); still queued: '
        '${[for (final entry in left) '${entry.kind} ${entry.changedFields?.join(', ') ?? ''}'.trim()].join('; ')}. '
        '“Alpha” reads ${alpha.colour} here; the server still has '
        '${server?['colour']}.';
    return gone == 2 &&
            stale.map((edit) => edit.name).toSet().containsAll({
              'Alpha',
              'Bravo',
            }) &&
            left.length == 2 &&
            left.where((e) => e.kind == FeatureKinds.labels).single.entityId ==
                c.id &&
            left.where((e) => e.kind == FeatureKinds.checklists).length == 1 &&
            alpha.colour == 'lime' &&
            server?['colour'] == 'yellow'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Too much or too little was given up, or it reached the server. '
            '$evidence',
          );
  } finally {
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// T1–T3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _batchPush(ScenarioContext ctx) async {
  final readings = _readingsSync(ctx);
  try {
    final written = await _repository(ctx)
        .addReadings(20, outOfRange: const {12, 17});
    final refused = {written[12].id, written[17].id};
    final send = await readings.send();
    final stored = [
      for (final reading in written)
        if (await _serverRecord(ctx, FeatureKinds.readings, reading.id) != null)
          reading.id,
    ];
    final left = await ctx.db.outbox.getEntries(
      kinds: const {FeatureKinds.readings},
    );

    final evidence =
        '${send.summary}. Refused: ${send.rejected.length} — '
        '${send.rejected.keys.every(refused.contains) ? 'the two out of range' : 'others'} '
        '(${send.rejected.values.toSet().join('; ')}); stored on the '
        'server: ${stored.length}; still queued: ${left.length}, each with '
        '${left.map((e) => e.tryCount).toSet().join(', ')} attempt(s).';
    return send.requests == 1 &&
            send.batchRequests == 1 &&
            send.exchanges.single.ids.length == 20 &&
            send.sent == 18 &&
            send.rejected.keys.toSet().containsAll(refused) &&
            send.rejected.length == 2 &&
            stored.length == 18 &&
            left.length == 2
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The readings did not go out in one request, or a refusal took '
            'the others with it. $evidence',
          );
  } finally {
    readings.dispose();
  }
}

Future<ScenarioOutcome> _pushConcurrency(ScenarioContext ctx) async {
  final readings = _readingsSync(ctx, batchSize: 10);
  try {
    await _repository(ctx).addReadings(60);
    final send = await readings.send();
    final sizes = [for (final e in send.exchanges) e.ids.length];

    final evidence =
        '${send.summary}. Batches of $sizes; statuses '
        '${[for (final e in send.exchanges) e.status]}.';
    return send.batchRequests == 6 &&
            send.requests == 6 &&
            sizes.every((size) => size == 10) &&
            send.maxInFlight == 2 &&
            send.sent == 60
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The batches were not ten operations each, two at a time. '
            '$evidence',
          );
  } finally {
    readings.dispose();
  }
}

Future<ScenarioOutcome> _retryAfter(ScenarioContext ctx) async {
  const backoff = Duration(milliseconds: 250);
  final readings = _readingsSync(ctx, backoffMin: backoff);
  try {
    await _simulate(ctx, 'throttle', {
      'requests': 1,
      'retryAfter': 2,
      'kind': FeatureKinds.readings,
    });
    await _repository(ctx).addReadings(5);
    final send = await readings.send();
    final statuses = [for (final e in send.exchanges) e.status];
    final wait = send.waits.isEmpty ? null : send.waits.single;
    final left = await ctx.db.outbox.getEntries(
      kinds: const {FeatureKinds.readings},
    );

    final evidence =
        'Answers $statuses; the 429 said Retry-After '
        '${send.exchanges.first.retryAfter?.inSeconds} s; the batch was '
        'sent again after ${wait == null ? '—' : '${(wait.inMilliseconds / 1000).toStringAsFixed(2)} s'} '
        "(the transport's own backoff: ${backoff.inMilliseconds} ms); "
        '${send.sent} sent, ${left.length} left queued.';
    return statuses.length == 2 &&
            statuses.first == 429 &&
            statuses.last == 200 &&
            wait != null &&
            wait >= const Duration(seconds: 2) &&
            wait < const Duration(seconds: 3) &&
            send.sent == 5 &&
            left.isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The transport did not wait what the server asked. $evidence',
          );
  } finally {
    readings.dispose();
  }
}

// ---------------------------------------------------------------------------
// Shared
// ---------------------------------------------------------------------------

FeatureRepository _repository(ScenarioContext ctx) =>
    FeatureRepository(ctx.db, userId: ctx.user, deviceId: _device);

/// An engine of the checklists and their items, as the session's syncs
/// them — the parent before its children, with no retries.
SyncEngine<AppDatabase> _checklistEngine(
  ScenarioContext ctx,
  http.Client client,
) => SyncEngine<AppDatabase>(
  db: ctx.db,
  transport: RestTransport(
    base: Uri.parse(ctx.backendUrl),
    token: ctx.bearer,
    client: _DeviceClient(client),
    maxRetries: 0,
    backoffMin: const Duration(milliseconds: 1),
    requestTimeout: const Duration(seconds: 30),
  ),
  tables: [checklistSyncTable(ctx.db), checklistItemSyncTable(ctx.db)],
  tableConflictConfigs: featureConflictConfigs,
);

ReadingsSync _readingsSync(
  ScenarioContext ctx, {
  int batchSize = 25,
  Duration backoffMin = const Duration(milliseconds: 250),
}) => ReadingsSync(
  db: ctx.db,
  backendUrl: Uri.parse(ctx.backendUrl),
  token: ctx.bearer,
  client: ctx.client,
  device: _device,
  batchSize: batchSize,
  backoffMin: backoffMin,
);

/// Says which device the scenario's requests come from.
final class _DeviceClient extends http.BaseClient {
  new(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['X-Device-Id'] = _device;
    return _inner.send(request);
  }
}

Future<int> _pragma(AppDatabase db, String name) async =>
    (await db.customSelect('PRAGMA $name').getSingle()).read<int>(name);

Future<int?> _rowid(AppDatabase db, String id) async =>
    (await db
            .customSelect(
              'SELECT rowid AS r FROM checklists WHERE id = ?',
              variables: [Variable.withString(id)],
            )
            .getSingleOrNull())
        ?.read<int>('r');

Future<int> _items(AppDatabase db, String checklist) async =>
    (await db
            .customSelect(
              'SELECT COUNT(*) AS c FROM checklist_items WHERE checklist_id = ?',
              variables: [Variable.withString(checklist)],
            )
            .getSingle())
        .read<int>('c');

/// How many of [checklist]'s items are left after the checklist is written
/// again with `INSERT OR REPLACE` — measured in a transaction that is
/// rolled back, so nothing of it stays.
Future<int> _itemsAfterReplace(AppDatabase db, String checklist) async {
  var left = -1;
  try {
    await db.transaction(() async {
      final row = await db
          .customSelect(
            'SELECT id, user_id, device_id, title, updated_at FROM checklists '
            'WHERE id = ?',
            variables: [Variable.withString(checklist)],
          )
          .getSingle();
      await db.customStatement(
        'INSERT OR REPLACE INTO checklists '
        '(id, user_id, device_id, title, updated_at) VALUES (?, ?, ?, ?, ?)',
        [
          row.read<String>('id'),
          row.readNullable<String>('user_id'),
          row.readNullable<String>('device_id'),
          row.read<String>('title'),
          row.read<String>('updated_at'),
        ],
      );
      left = await _items(db, checklist);
      throw const _RolledBack();
    });
  } on _RolledBack {
    // What was measured is all this was for.
  }
  return left;
}

final class const _RolledBack() implements Exception {}

/// The record [id] of [kind] as the server has it — `null` when it has no
/// live one.
Future<Map<String, Object?>?> _serverRecord(
  ScenarioContext ctx,
  String kind,
  String id,
) async {
  final response = await ctx.get(
    Uri.parse('${ctx.backendUrl}/$kind/${Uri.encodeComponent(id)}'),
    headers: ctx.authorization,
  );
  if (response.statusCode != 200) return null;
  return (jsonDecode(response.body) as Map).cast<String, Object?>();
}

/// Arms or plays a `POST /simulate/<what>` hook with the scenario's token.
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
