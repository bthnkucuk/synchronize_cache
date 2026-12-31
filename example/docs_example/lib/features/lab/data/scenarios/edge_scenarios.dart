import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// The edge cases of the app review of 2026-09-28 (§2) that had no
/// scenario, and the fixes of 2026-09-27 that had no proof a browser could
/// run: each checked against the real engine and the demo's backend, as a
/// user made up for the run, on the scratch database.
///
/// Ids: `E<n>` is row n of the review's edge-case table; the others are the
/// ids of `REVIEW_FINDINGS.md`.
final List<Scenario> edgeScenarios = [
  const Scenario(
    id: 'E1',
    title: 'Offline: one item created, edited and deleted before a sync',
    expectation:
        'The edit is folded into the creation that waits, the delete is an '
        'operation of its own: two operations, sent in the order they were '
        'made — a PUT, then a DELETE — and the item ends deleted on the '
        'server, with nothing left queued.',
    run: _createEditDeleteOffline,
  ),
  const Scenario(
    id: 'E2',
    title: 'An edit of an item another device deleted',
    expectation:
        'The conflict says the server holds a tombstone (isServerDeleted), '
        'not that the item was edited; keeping this device\'s version brings '
        'the todo back with the edit, and a note comes back by itself — '
        '"an edit beats a delete".',
    run: _editOfWhatWasDeleted,
  ),
  const Scenario(
    id: 'E5',
    title: 'Two devices edit different fields of one item',
    expectation:
        'With the default strategy (autoPreserve) both edits survive: the '
        'title from here, the priority from there — and the merge names the '
        'other device\'s field, not the fields both hold alike.',
    run: _differentFieldsMerge,
  ),
  const Scenario(
    id: 'E13',
    title: 'A burst of edits with "send right after every change"',
    expectation:
        'Five edits of one item within the push\'s debounce go out as one '
        'request, carrying the last of them.',
    run: _burstIsOneRequest,
  ),
  const Scenario(
    id: 'E15',
    title: 'A wake from the server during a push that does not pull',
    expectation:
        'A pull asked for while the push after a write is under way waits for '
        'it and then pulls: another device\'s change, made meanwhile, arrives '
        '(WL-4; it used to join the push and pull nothing).',
    run: _wakeDuringPushOnlyRun,
  ),
  const Scenario(
    id: 'E12',
    title: 'Many pages',
    expectation:
        'Fifty rows another device wrote, pulled twenty at a time: three '
        'requests, each after the page before, and every row arrives once.',
    run: _manyPages,
  ),
  const Scenario(
    id: 'E11',
    title: "This device's clock is off",
    expectation:
        'With the engine\'s clock a week ahead, the next sync is a full '
        'resync (SyncConfig.clock); with the writer\'s clock hours behind, an '
        'edit that meets another device\'s is still a conflict — versions '
        'are the server\'s, not the device\'s time. (The backend has no hook '
        'to skew its own clock: that half is not tried.)',
    run: _clockSkew,
  ),
  const Scenario(
    id: 'E22',
    title: 'Two tabs of one device: two engines, one database',
    expectation:
        'Both sync at once: the change reaches the server once — a second '
        'send of it carries the same idempotency key, which the server '
        'knows — nothing is lost, nothing stuck, and nobody is asked about '
        'a conflict with themselves.',
    run: _twoEnginesOneDatabase,
  ),
  const Scenario(
    id: 'C-1',
    title: 'A pulled update keeps the row\'s child rows',
    expectation:
        'With foreign keys on and a child table declared ON DELETE CASCADE, '
        'a pull that updates the parent row leaves its children where they '
        'are (the pull used to write rows with INSERT OR REPLACE, which '
        'deletes them).',
    run: _pullKeepsChildRows,
  ),
  const Scenario(
    id: 'C-2',
    title: 'An edit queued behind a resolved conflict keeps the resolution',
    expectation:
        'The server wins the conflict of the first edit; the second edit, '
        'queued behind it, goes out as the server\'s row with its own field '
        'on top — the other device\'s change is not undone by it.',
    run: _queuedEditCarriesTheResolution,
  ),
  const Scenario(
    id: 'C-5',
    title: 'The outbox keeps its order when the clock goes back',
    expectation:
        'An edit made after the device clock stepped back an hour is queued '
        'after the one before it, and sent after it: the server ends with '
        'the later edit.',
    run: _outboxOrderSurvivesAClockStep,
  ),
  const Scenario(
    id: 'R-1',
    title: 'A forced push carries an idempotency key of its own',
    expectation:
        'The push that keeps this device\'s version after a conflict is sent '
        'with a key of its own ("<opId>:force:…"), not the key of the request '
        'the server answered with 409 — a server that replays answers by key '
        'would answer it 409 again, for ever.',
    run: _forcePushHasItsOwnKey,
  ),
  const Scenario(
    id: 'K1-12',
    title: 'A delete that meets an edit, under the default strategy',
    expectation:
        'Deleted here after another device edited it: autoPreserve keeps the '
        'edit (the delete is dropped), the item is back on this device, and '
        'nothing stays queued to be tried again at every sync.',
    run: _deleteMeetsAnEdit,
  ),
];

// ---------------------------------------------------------------------------
// E1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _createEditDeleteOffline(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 30, inner: ctx.client);
  final engine = _todosEngine(ctx, client);
  try {
    final writer = _todoWriter(ctx);
    final now = DateTime.now().toUtc();
    final todo = Todo(id: _id(), title: 'Made offline', updatedAt: now);

    // No sync in between: as good as offline.
    await writer.insertAndEnqueue(todo);
    final edited = Todo(
      id: todo.id,
      title: 'Made offline, edited',
      updatedAt: now.add(const Duration(seconds: 1)),
    );
    await writer.replaceAndEnqueue(
      edited,
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    await writer.writeAndEnqueueDelete(
      localWrite: () async =>
          (ctx.db.update(ctx.db.todos)..where((t) => t.id.equals(todo.id)))
              .write(TodosCompanion(deletedAtLocal: Value(DateTime.now()))),
      id: todo.id,
    );
    final queued = await ctx.db.outbox.take();

    await engine.sync();
    final sent = [
      for (final request in client.requests)
        if (request.url.path.endsWith('/todos/${todo.id}')) request.method,
    ];
    final left = (await ctx.db.outbox.take()).length;
    final server = await _serverRecord(ctx, 'todos', todo.id);

    final firstPayload = queued.isEmpty || queued.first is! UpsertOp
        ? null
        : (queued.first as UpsertOp).payloadJson['title'];
    final evidence =
        'Queued: ${queued.map(_describeOp).join(', ')} (the creation carries '
        '"$firstPayload"). Sent: ${sent.join(', ')}. Left queued: $left. The '
        'server: ${server == null ? 'nothing' : 'deleted_at='
                  '${server['deleted_at']}'}.';

    final passed =
        queued.length == 2 &&
        queued.first is UpsertOp &&
        queued.last is DeleteOp &&
        firstPayload == 'Made offline, edited' &&
        sent.length == 2 &&
        sent.first == 'PUT' &&
        sent.last == 'DELETE' &&
        left == 0 &&
        (server == null || server['deleted_at'] != null);
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The operations of one item were not sent as queued, or the '
            'edit went out as a request of its own. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _editOfWhatWasDeleted(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  Conflict? seen;
  final engine = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: _transport(ctx, client),
    tables: [todoSyncTable(ctx.db), noteSyncTable(ctx.db)],
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      // "Bring it back": this device's version.
      conflictResolver: (conflict) async {
        seen = conflict;
        return const AcceptClient();
      },
    ),
    tableConflictConfigs: {
      'notes': TableConflictConfig(
        strategy: ConflictStrategy.manual,
        resolver: (conflict) => resolveNoteConflict(conflict, log: (_) {}),
      ),
    },
  );
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Deleted there');
    final note = Note(
      id: _id(),
      title: 'Deleted there too',
      body: '',
      updatedAt: DateTime.now().toUtc(),
    );
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(noteSyncTable(ctx.db))
        .insertAndEnqueue(note);
    await engine.sync();
    final syncedNote = (await (ctx.db.select(
      ctx.db.notes,
    )..where((n) => n.id.equals(note.id))).getSingle());

    // Another device deletes both; this one edits both.
    for (final (kind, id) in [('todos', todo.id), ('notes', note.id)]) {
      await _deleteOnServer(ctx, kind, id);
    }
    await _todoWriter(ctx).replaceAndEnqueue(
      _copy(todo, title: 'Edited here'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(noteSyncTable(ctx.db))
        .replaceAndEnqueue(
          Note(
            id: note.id,
            title: 'Edited here too',
            body: syncedNote.body,
            updatedAt: syncedNote.updatedAt,
          ),
          baseUpdatedAt: syncedNote.updatedAt,
          changedFields: {'title'},
        );

    await engine.sync();
    final serverTodo = await _serverRecord(ctx, 'todos', todo.id);
    final serverNote = await _serverRecord(ctx, 'notes', note.id);
    final conflict = seen;

    final evidence =
        'The todo\'s conflict: isServerDeleted=${conflict?.isServerDeleted}, '
        'isDelete=${conflict?.isDelete}. Kept this device\'s version: the '
        'server\'s todo has deleted_at=${serverTodo?['deleted_at']}, title '
        '"${serverTodo?['title']}". The note, settled by itself: '
        'deleted_at=${serverNote?['deleted_at']}, title '
        '"${serverNote?['title']}".';
    final passed =
        conflict != null &&
        conflict.isServerDeleted &&
        !conflict.isDelete &&
        serverTodo?['deleted_at'] == null &&
        serverTodo?['title'] == 'Edited here' &&
        serverNote?['deleted_at'] == null &&
        serverNote?['title'] == 'Edited here too';
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'An edit of a deleted item was not told apart, or did not bring '
            'it back. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _differentFieldsMerge(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(ctx, client);
  final merges = <DataMergedEvent>[];
  final events = engine.events.listen((event) {
    if (event is DataMergedEvent) merges.add(event);
  });
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Two fields');
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});
    await _todoWriter(ctx).replaceAndEnqueue(
      _copy(todo, title: 'Two fields, renamed here'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );

    final stats = await engine.sync();
    await Future<void>.delayed(Duration.zero);
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final merge = merges.isEmpty ? null : merges.single;
    final theirs = merge?.serverFields.difference(ConflictUtils.systemFields);

    final evidence =
        'conflicts=${stats.conflicts}; the server has title '
        '"${server?['title']}" and priority ${server?['priority']}; the merge '
        'took ${merge?.localFields} from here and $theirs from the other '
        'device.';
    final passed =
        stats.conflicts == 1 &&
        server?['title'] == 'Two fields, renamed here' &&
        server?['priority'] == 1 &&
        (merge?.localFields.contains('title') ?? false) &&
        theirs != null &&
        theirs.contains('priority') &&
        !theirs.contains('title');
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'One of the two edits was lost, or the merge named the wrong '
            'fields. $evidence',
          );
  } finally {
    await events.cancel();
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E13
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _burstIsOneRequest(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(
    ctx,
    client,
    config: const SyncConfig(pushOnEnqueue: true),
  );
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Burst');
    final writer = _todoWriter(ctx);
    final mark = client.requests.length;

    var current = todo;
    for (var i = 1; i <= 5; i++) {
      final next = _copy(current, title: 'Burst $i');
      await writer.replaceAndEnqueue(
        next,
        baseUpdatedAt: todo.updatedAt,
        changedFields: {'title'},
      );
      current = next;
    }
    // The debounce, then the request.
    await _eventually(() async => (await ctx.db.outbox.take()).isEmpty);

    final puts = client.requests
        .skip(mark)
        .where((r) => r.method == 'PUT' && r.url.path.endsWith(todo.id))
        .length;
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final evidence =
        'Five edits sent in $puts request(s); the server has '
        '"${server?['title']}".';
    return puts == 1 && server?['title'] == 'Burst 5'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A burst of edits of one item was not one request. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E15
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _wakeDuringPushOnlyRun(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(ctx, client);
  try {
    final pushed = await _createAndSync(ctx, engine, title: 'Pushed');
    final other = await _createAndSync(ctx, engine, title: 'Changed there');

    // The next request of this user — the push — takes a moment.
    await _simulate(ctx, 'delay', {'milliseconds': 1500, 'requests': 1});
    await _todoWriter(ctx).replaceAndEnqueue(
      _copy(pushed, title: 'Pushed, edited'),
      baseUpdatedAt: pushed.updatedAt,
      changedFields: {'title'},
    );
    final push = engine.sync(
      pushKinds: const {'todos'},
      pullKinds: const {},
      trigger: SyncTrigger.enqueue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    // Meanwhile another device changes the other todo, and the server says
    // so: a wake.
    await _simulate(ctx, 'prioritize', {'id': other.id, 'priority': 1});
    final wake = engine.sync(
      pushKinds: const {},
      pullKinds: const {'todos'},
      trigger: SyncTrigger.wake,
    );
    await Future.wait([push, wake]);

    final local = await _localTodo(ctx, other.id);
    final order = [
      for (final response in client.responses)
        if (response.url.path.endsWith('/todos/${pushed.id}') &&
            response.method == 'PUT')
          'PUT'
        else if (response.url.path.endsWith('/todos') &&
            response.method == 'GET')
          'GET',
    ];
    final lastPut = order.lastIndexOf('PUT');
    final pulledAfter = lastPut != -1 && order.skip(lastPut).contains('GET');
    final evidence =
        'Answers, in order: ${order.join(', ')}. The other device\'s change '
        'on this device: priority ${local?.priority}.';
    return pulledAfter && local?.priority == 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The wake joined the push and pulled nothing: the change waits '
            'for the next sync. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E12
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _manyPages(ScenarioContext ctx) async {
  const rows = 50;
  const pageSize = 20;
  final client = RecordingClient(maxRequests: 120, inner: ctx.client);
  final engine = _todosEngine(
    ctx,
    client,
    config: const SyncConfig(pageSize: pageSize),
  );
  try {
    // Another device writes them.
    final ids = <String>{};
    for (var i = 0; i < rows; i++) {
      final id = _id();
      ids.add(id);
      await _putOnServer(ctx, 'todos', {
        'id': id,
        'title': 'Page row $i',
        'completed': false,
        'priority': 3,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
    final mark = client.requests.length;

    await engine.sync(pushKinds: const {}, pullKinds: const {'todos'});

    final pages = client.requests
        .skip(mark)
        .where((r) => r.method == 'GET' && r.url.path.endsWith('/todos'))
        .toList();
    final local = await ctx.db.select(ctx.db.todos).get();
    final arrived = {for (final todo in local) todo.id}.intersection(ids);
    final evidence =
        '$rows rows, pages of $pageSize: ${pages.length} request(s) '
        '(${pages.map((p) => p.url.queryParameters['pageToken'] == null ? 'first' : 'next').join(', ')}); '
        '${arrived.length} arrived, ${local.length} local rows.';
    return pages.length >= 3 &&
            arrived.length == rows &&
            local.length == rows &&
            pages.skip(1).every((p) => p.url.queryParameters.isNotEmpty)
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The pull stopped early, or brought a row twice. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E11
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _clockSkew(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 60, inner: ctx.client);
  final onTime = _todosEngine(ctx, client);
  final resyncs = <FullResyncStarted>[];
  SyncEngine<AppDatabase>? ahead;
  StreamSubscription<SyncEvent>? events;
  try {
    // A first sync on time: a full resync, and the time of it recorded.
    final todo = await _createAndSync(ctx, onTime, title: 'Clock');
    onTime.dispose();

    // The same device a week later — as its clock says.
    ahead = _todosEngine(
      ctx,
      client,
      config: SyncConfig(
        clock: () => DateTime.now().add(const Duration(days: 8)),
        conflictStrategy: ConflictStrategy.manual,
        conflictResolver: (_) async => const DeferResolution(),
      ),
    );
    events = ahead.events.listen((event) {
      if (event is FullResyncStarted) resyncs.add(event);
    });
    await ahead.sync(pushKinds: const {}, pullKinds: const {'todos'});

    // Another device edits; this one edits after it — by the server's
    // clock — while its own clock says two hours earlier.
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});
    final late = SyncWriter<AppDatabase>(
      ctx.db,
      clock: () => DateTime.now().toUtc().subtract(const Duration(hours: 2)),
    ).forTable(todoSyncTable(ctx.db));
    await late.replaceAndEnqueue(
      _copy(
        todo,
        title: 'Clock, edited',
        updatedAt: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
      ),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    final stats = await ahead.sync(
      pushKinds: const {'todos'},
      pullKinds: const {},
    );
    await Future<void>.delayed(Duration.zero);

    final evidence =
        'A week ahead, the next sync started ${resyncs.length} full '
        'resync(s) (${resyncs.map((r) => r.reason.name).join(', ')}). Two '
        'hours behind, the edit met the other device\'s: '
        '${stats.conflicts} conflict(s). The server\'s own clock was left '
        'alone: the backend has no hook to skew it.';
    return resyncs.any((r) => r.reason == FullResyncReason.scheduled) &&
            stats.conflicts == 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The device clock decided something the server\'s versions '
            'should have. $evidence',
          );
  } finally {
    await events?.cancel();
    ahead?.dispose();
    if (!onTime.isDisposed) onTime.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// E22
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _twoEnginesOneDatabase(ScenarioContext ctx) async {
  final firstClient = RecordingClient(maxRequests: 30, inner: ctx.client);
  final secondClient = RecordingClient(maxRequests: 30, inner: ctx.client);
  var asked = 0;
  SyncEngine<AppDatabase> tab(RecordingClient client) =>
      SyncEngine<AppDatabase>(
        db: ctx.db,
        transport: _transport(ctx, client),
        tables: [todoSyncTable(ctx.db)],
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (_) async {
            asked++;
            return const DeferResolution();
          },
        ),
      );
  final first = tab(firstClient);
  final second = tab(secondClient);
  try {
    final todo = Todo(
      id: _id(),
      title: 'Written in one tab',
      updatedAt: DateTime.now().toUtc(),
    );
    await _todoWriter(ctx).insertAndEnqueue(todo);

    await Future.wait([first.sync(), second.sync()]);
    final puts = [
      for (final client in [firstClient, secondClient])
        ...client.requests.where(
          (r) => r.method == 'PUT' && r.url.path.endsWith(todo.id),
        ),
    ];
    final keys = {for (final put in puts) put.headers['X-Idempotency-Key']};
    final left = (await ctx.db.outbox.take()).length;
    final stuck = (await first.getStuckOperations()).length;
    final server = await _serverRecord(ctx, 'todos', todo.id);

    final evidence =
        'Sent ${puts.length} time(s), with ${keys.length} key(s); asked about '
        'a conflict $asked time(s); $left left queued, $stuck stuck; the '
        'server has "${server?['title']}".';
    return server?['title'] == todo.title &&
            keys.length == 1 &&
            asked == 0 &&
            left == 0 &&
            stuck == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Two engines on one database lost the change, or ran into '
            'themselves. $evidence',
          );
  } finally {
    first.dispose();
    second.dispose();
    firstClient.close();
    secondClient.close();
  }
}

// ---------------------------------------------------------------------------
// C-1
// ---------------------------------------------------------------------------

/// A table of the scenario's own, whose rows belong to a todo and go with
/// it: `ON DELETE CASCADE`.
const _childTable = 'scenario_todo_steps';

Future<ScenarioOutcome> _pullKeepsChildRows(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 30, inner: ctx.client);
  final engine = _todosEngine(ctx, client);
  final db = ctx.db;
  try {
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement(
      'CREATE TABLE IF NOT EXISTS $_childTable (id TEXT PRIMARY KEY, '
      'todo_id TEXT NOT NULL REFERENCES todos (id) ON DELETE CASCADE)',
    );
    final todo = await _createAndSync(ctx, engine, title: 'Has steps');
    await db.customStatement(
      'INSERT INTO $_childTable (id, todo_id) VALUES (?, ?)',
      [_id(), todo.id],
    );

    // Another device changes the todo; this one pulls the update.
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});
    await engine.sync(pushKinds: const {}, pullKinds: const {'todos'});

    final steps = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM $_childTable WHERE todo_id = ?',
          variables: [Variable.withString(todo.id)],
        )
        .getSingle();
    final count = steps.read<int>('n');
    final local = await _localTodo(ctx, todo.id);
    final evidence =
        'The pull brought priority ${local?.priority}; the todo\'s steps '
        'left: $count of 1.';
    return local?.priority == 1 && count == 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The pulled update deleted the row\'s children. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
    await db.customStatement('DROP TABLE IF EXISTS $_childTable');
    await db.customStatement('PRAGMA foreign_keys = OFF');
  }
}

// ---------------------------------------------------------------------------
// C-2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _queuedEditCarriesTheResolution(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(
    ctx,
    client,
    config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
  );
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Resolved');
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});

    // Two edits, two operations: the second is queued behind the first.
    final writer = SyncWriter<AppDatabase>(
      ctx.db,
      coalesce: false,
    ).forTable(todoSyncTable(ctx.db));
    final retitled = _copy(todo, title: 'Resolved, retitled here');
    await writer.replaceAndEnqueue(
      retitled,
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    await writer.replaceAndEnqueue(
      _copy(retitled, description: 'Described here'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'description'},
    );

    await engine.sync(pushKinds: const {'todos'}, pullKinds: const {});
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final evidence =
        'The server has priority ${server?['priority']}, title '
        '"${server?['title']}", description "${server?['description']}".';
    return server?['priority'] == 1 &&
            server?['title'] == 'Resolved' &&
            server?['description'] == 'Described here'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The queued edit put back what the resolution had settled. '
            '$evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// C-5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _outboxOrderSurvivesAClockStep(
  ScenarioContext ctx,
) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(ctx, client);
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Order');
    final now = DateTime.now().toUtc();
    SyncEntityWriter<Todo, AppDatabase> writerAt(DateTime time) =>
        SyncWriter<AppDatabase>(
          ctx.db,
          coalesce: false,
          clock: () => time,
        ).forTable(todoSyncTable(ctx.db));

    await writerAt(now).replaceAndEnqueue(
      _copy(todo, title: 'Order, first'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    // The clock steps back an hour — an NTP correction, a time zone fixed
    // by hand — and the next edit is made.
    await writerAt(now.subtract(const Duration(hours: 1))).replaceAndEnqueue(
      _copy(todo, title: 'Order, second'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    final queued = await ctx.db.outbox.take();

    await engine.sync(pushKinds: const {'todos'}, pullKinds: const {});
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final titles = [
      for (final op in queued)
        if (op is UpsertOp) op.payloadJson['title'],
    ];
    final evidence =
        'Queued in this order: ${titles.join(' → ')}; the server has '
        '"${server?['title']}".';
    return titles.length == 2 &&
            titles.last == 'Order, second' &&
            server?['title'] == 'Order, second'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The clock stepping back put the later edit first: the earlier '
            'one overwrote it. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// R-1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _forcePushHasItsOwnKey(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  final engine = _todosEngine(
    ctx,
    client,
    config: const SyncConfig(conflictStrategy: ConflictStrategy.clientWins),
  );
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Forced');
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});
    await _todoWriter(ctx).replaceAndEnqueue(
      _copy(todo, title: 'Forced, mine'),
      baseUpdatedAt: todo.updatedAt,
      changedFields: {'title'},
    );
    final mark = client.requests.length;

    await engine.sync(pushKinds: const {'todos'}, pullKinds: const {});

    final puts = client.requests
        .skip(mark)
        .where((r) => r.method == 'PUT' && r.url.path.endsWith(todo.id))
        .toList();
    final first = puts.isEmpty ? null : puts.first.headers['X-Idempotency-Key'];
    final forced = [
      for (final put in puts)
        if (put.headers['X-Force-Update'] == 'true')
          put.headers['X-Idempotency-Key'],
    ];
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final evidence =
        'The push carried "$first"; the forced one "${forced.join(', ')}"; '
        'the server has "${server?['title']}".';
    return first != null &&
            forced.length == 1 &&
            forced.single != first &&
            forced.single!.startsWith('$first:force:') &&
            server?['title'] == 'Forced, mine'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The forced push reused the key of the request the server '
            'answered 409. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// K1-12
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _deleteMeetsAnEdit(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 40, inner: ctx.client);
  // The default configuration: autoPreserve.
  final engine = _todosEngine(ctx, client);
  try {
    final todo = await _createAndSync(ctx, engine, title: 'Edited there');
    await _simulate(ctx, 'prioritize', {'id': todo.id, 'priority': 1});
    await _todoWriter(ctx).writeAndEnqueueDelete(
      localWrite: () async =>
          (ctx.db.update(ctx.db.todos)..where((t) => t.id.equals(todo.id)))
              .write(TodosCompanion(deletedAtLocal: Value(DateTime.now()))),
      id: todo.id,
      baseUpdatedAt: todo.updatedAt,
    );

    final first = await engine.sync();
    final left = (await ctx.db.outbox.take()).length;
    final second = await engine.sync();
    final server = await _serverRecord(ctx, 'todos', todo.id);
    final local = await _localTodo(ctx, todo.id);

    final evidence =
        'The first sync met ${first.conflicts} conflict(s) and left $left '
        'queued; the next pushed ${second.pushed}. The server: deleted_at='
        '${server?['deleted_at']}, priority ${server?['priority']}; this '
        'device: deleted here=${local?.deletedAtLocal != null}, priority '
        '${local?.priority}.';
    return first.conflicts == 1 &&
            left == 0 &&
            second.pushed == 0 &&
            server?['deleted_at'] == null &&
            server?['priority'] == 1 &&
            local?.deletedAtLocal == null &&
            local?.priority == 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The delete went through over the edit, or sat in the queue to '
            'be tried again. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

String _id() => 'scenario-${_uuid.v4()}';

String _describeOp(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt == null ? 'create' : 'edit',
  DeleteOp() => 'delete',
};

RestTransport _transport(ScenarioContext ctx, http.Client client) =>
    RestTransport(
      base: Uri.parse(ctx.backendUrl),
      token: ctx.bearer,
      client: client,
      // Scenarios fail fast and alike every time: no retries.
      maxRetries: 0,
      backoffMin: const Duration(milliseconds: 1),
      requestTimeout: const Duration(seconds: 30),
    );

SyncEngine<AppDatabase> _todosEngine(
  ScenarioContext ctx,
  http.Client client, {
  SyncConfig config = const SyncConfig(),
}) => SyncEngine<AppDatabase>(
  db: ctx.db,
  transport: _transport(ctx, client),
  tables: [todoSyncTable(ctx.db)],
  config: config,
);

SyncEntityWriter<Todo, AppDatabase> _todoWriter(ScenarioContext ctx) =>
    SyncWriter<AppDatabase>(ctx.db).forTable(todoSyncTable(ctx.db));

/// Creates a todo here, syncs, and returns the row as the server's version
/// left it.
Future<Todo> _createAndSync(
  ScenarioContext ctx,
  SyncEngine<AppDatabase> engine, {
  required String title,
}) async {
  final todo = Todo(id: _id(), title: title, updatedAt: DateTime.now().toUtc());
  await _todoWriter(ctx).insertAndEnqueue(todo);
  await engine.sync();
  return (await _localTodo(ctx, todo.id))!;
}

Todo _copy(
  Todo todo, {
  String? title,
  String? description,
  DateTime? updatedAt,
}) => Todo(
  id: todo.id,
  userId: todo.userId,
  title: title ?? todo.title,
  description: description ?? todo.description,
  completed: todo.completed,
  priority: todo.priority,
  dueDate: todo.dueDate,
  updatedAt: updatedAt ?? todo.updatedAt,
);

Future<Todo?> _localTodo(ScenarioContext ctx, String id) => (ctx.db.select(
  ctx.db.todos,
)..where((t) => t.id.equals(id))).getSingleOrNull();

/// What the server holds for [kind]/[id] — a tombstone too — or `null`.
Future<Map<String, Object?>?> _serverRecord(
  ScenarioContext ctx,
  String kind,
  String id,
) async {
  // A pull of everything since the beginning: `GET /kind/id` answers a
  // tombstone with 404.
  final response = await ctx.get(
    Uri.parse('${ctx.backendUrl}/$kind')
        .replace(queryParameters: {'updatedSince': '2000-01-01T00:00:00.000Z'}),
    headers: ctx.authorization,
  );
  if (response.statusCode != 200) return null;
  final items =
      (jsonDecode(response.body) as Map<String, dynamic>)['items']
          as List<dynamic>;
  for (final item in items.cast<Map<String, dynamic>>()) {
    if (item['id'] == id) return item.cast<String, Object?>();
  }
  return null;
}

/// Another device deletes [kind]/[id] for good.
Future<void> _deleteOnServer(
  ScenarioContext ctx,
  String kind,
  String id,
) async {
  final response = await ctx.delete(
    Uri.parse('${ctx.backendUrl}/$kind/$id'),
    headers: {...ctx.authorization, 'X-Force-Delete': 'true'},
  );
  if (response.statusCode >= 300) {
    throw StateError('DELETE /$kind/$id failed: ${response.statusCode}');
  }
}

/// Another device writes [record] of [kind].
Future<void> _putOnServer(
  ScenarioContext ctx,
  String kind,
  Map<String, Object?> record,
) async {
  final url = Uri.parse('${ctx.backendUrl}/$kind/${record['id']}');
  final headers = {...ctx.authorization, 'Content-Type': 'application/json'};
  final body = jsonEncode(record);
  final response =
      await (ctx.client?.put(url, headers: headers, body: body) ??
          http.put(url, headers: headers, body: body));
  if (response.statusCode >= 300) {
    throw StateError('PUT /$kind failed: ${response.statusCode}');
  }
}

/// Arms or runs one of the backend's `POST /simulate/<what>` hooks, for the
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

/// Waits until [condition] holds, at most [timeout].
Future<void> _eventually(
  Future<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
