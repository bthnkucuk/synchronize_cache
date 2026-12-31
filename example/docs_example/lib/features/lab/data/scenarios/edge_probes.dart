/// The probes of the edge-cases round (2026-10-02, `.claude/reviews/
/// 2026-10-02/edge_cases.md`): the conditions a real deployment meets that
/// no scenario tried — hostile ids and titles, a 5 MB note, pages of one row
/// and of ten thousand, a server that forgets everything, a version it
/// cannot read, a write it answered too late, three devices of one user, a
/// conflict answered on two devices at once, one id created on two. Each
/// runs as the lab runs a probe — a user made up for it, the scratch
/// database as this device, a database of its own for each other device —
/// and prints every number it saw, PASS or FAIL. Their entries are in
/// `syncScenarios`, after P34.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/scratch_reset.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/sync/data/notes_conflict_policy.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:search_engine/search_engine.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// The databases the other devices of a probe keep.
const _deviceB = 'docs_example_scenarios_edge_b';
const _deviceC = 'docs_example_scenarios_edge_c';

/// P45's device: its search engine installs triggers, which must not fire in
/// the other probes' databases.
const _searchDevice = 'docs_example_scenarios_edge_search';

/// P37: the size of the note's body, in UTF-16 code units.
const edgeNoteBodyLength = 5 * 1024 * 1024;

/// P38: the tags another device writes at once, and the page sizes they
/// are pulled with.
const edgeSeededTags = 1200;
const edgeLateTags = 25;
const edgeLargePage = 10000;

/// P41: how long the backend holds the write, and how long the client
/// waits for an answer.
const edgeHeldWrite = Duration(milliseconds: 1500);
const edgeTimeout = Duration(milliseconds: 500);

/// P45: the todos another device writes, and the page size they are pulled
/// with while the index is built.
const edgePulledTodos = 1000;
const edgePullPage = 50;
const edgePageDelay = Duration(milliseconds: 40);

final List<Scenario> edgeRoundProbes = [
  const Scenario(
    id: 'P35',
    title: 'Ids of every shape go there and back',
    expectation:
        'Thirteen ids — one character, a thousand, with /, #, ?, %, spaces, '
        'accents, emoji with joiners, Hebrew, three dots — are each written, '
        'read back one by one, pulled by another device and deleted: every '
        'request names exactly that id, and the other device ends with every '
        'one of them, and with every one deleted.',
    run: idsGoThereAndBack,
  ),
  const Scenario(
    id: 'P36',
    title: 'Titles of every script go there and back',
    expectation:
        'Emoji with skin tones and joiners, Hebrew, Arabic, direction marks, '
        'zero-width spaces and a byte order mark inside a title, a combining '
        'accent, tabs and new lines are written here and pulled by another '
        'device: the server and the other device hold each title code unit '
        'for code unit as it was written. Text a device cannot read back as '
        'it was written is refused here, the field named, before it is '
        'written anywhere — and so is on neither the server nor the other '
        'device: an emoji cut in half (not valid UTF-16: SQLite would keep '
        'U+FFFD on every device, the server what it was sent), a NUL (a '
        'browser reads the text back cut there) and a byte order mark at the '
        'start (decoding UTF-8 drops it on every device).',
    run: titlesGoThereAndBack,
  ),
  const Scenario(
    id: 'P37',
    title: 'A 5 MB note goes there and back',
    expectation:
        'A note whose body is 5 MB of text is sent in one request and pulled '
        'by another device intact; both times are printed.',
    run: aBigNoteGoesThereAndBack,
  ),
  const Scenario(
    id: 'P38',
    title: 'A page of ten thousand, and a page of one',
    expectation:
        'Another device writes 1,200 tags at once: pulled with a page size '
        'of 10,000 — which the server cuts to its own most — every tag '
        'arrives once, the next page asked for by its token; 25 more pulled '
        'a tag a page arrive once each, in 25 pages and one empty one.',
    run: pagesOfAnySize,
  ),
  const Scenario(
    id: 'P39',
    title: 'The server forgets everything',
    expectation:
        'After the server loses this user\'s records (its memory gone, as '
        'a restart of the demo\'s backend does): an edit queued here creates '
        'its record again, a delete of a forgotten record is done, the record '
        'nobody touches stays on this device alone — a full resync keeps it '
        '— and a full resync that clears the tables leaves this device as '
        'the server is.',
    run: theServerForgets,
  ),
  const Scenario(
    id: 'P40',
    title: 'A version the server cannot use is never a free write',
    expectation:
        'A write based on a version from the future is a conflict. One whose '
        'version is not a date ("not-a-date", 12345), and a delete with '
        'such a version, are refused — a 409 or a 400 — never applied as '
        'if no version had been sent.',
    run: anUnusableVersionIsRefused,
  ),
  const Scenario(
    id: 'P41',
    title: 'A write the server answered too late',
    expectation:
        'The backend holds a write for 1.5 s, the client gives up after '
        '0.5 s and sends it again under the same idempotency key: the server '
        'stores it once, this device holds the version the server holds, no '
        'conflict, and the next edit goes through on it. Needs the demo\'s '
        'backend.',
    run: aWriteAnsweredTooLate,
  ),
  const Scenario(
    id: 'P42',
    title: 'Three devices of one user, two of them offline',
    expectation:
        'A note edited on A while B and C, offline, edit it too: B\'s body '
        'and C\'s title each meet the newer version as a conflict and merge '
        'into it; a note A deletes while B edits comes back with B\'s edit; '
        'afterwards A, B, C and the server hold the same two notes.',
    run: threeDevicesOfOneUser,
  ),
  const Scenario(
    id: 'P43',
    title: 'A conflict answered on two devices at once',
    expectation:
        'B\'s dialog is open on a conflict while A resolves the same one: '
        'B\'s answer, when it comes, does not write over A\'s resolution '
        'unseen — B is asked again, against what A wrote.',
    run: aConflictAnsweredTwice,
  ),
  const Scenario(
    id: 'P44',
    title: 'One id created on two devices',
    expectation:
        'Two devices create a todo with the same id — an id made from the '
        'date, not a UUID — while both are offline: the second creation to '
        'reach the server is a conflict, not a silent overwrite of the '
        'first.',
    run: oneIdCreatedTwice,
  ),
  const Scenario(
    id: 'P45',
    title: 'The index keeps up while a thousand rows are pulled',
    expectation:
        'Another device writes 1,000 todos; this device pulls them fifty a '
        'page, a page every 40 ms, while its search engine indexes as the '
        'rows land: passes run between the pages, every todo is found once '
        'by the word they share, and no pull page and no indexing pass '
        'fails.',
    run: indexingDuringAPull,
  ),
];

// ---------------------------------------------------------------------------
// P35
// ---------------------------------------------------------------------------

/// P35: ids of every shape — written, read back, pulled elsewhere, deleted.
Future<ScenarioOutcome> idsGoThereAndBack(ScenarioContext ctx) async {
  final run = _uuid.v4().substring(0, 8);
  // One UTF-16 code unit: a CJK ideograph nobody else's run will have
  // written (the backend keys every user's records by id alone).
  final single = String.fromCharCode(0x4E00 + Random().nextInt(0x5000));
  final ids = <String>[
    single,
    'edge-$run-'.padRight(1000, 'x'),
    'edge-$run-a/b',
    'edge-$run-a#b',
    'edge-$run-a?b=c&d',
    'edge-$run-100%',
    'edge-$run-a%2Fb',
    'edge-$run- a b ',
    'edge-$run-ünïçødé',
    'edge-$run-🙂👨‍👩‍👧',
    'edge-$run-שלום',
    'edge-$run-...',
    'edge-$run-a+b;c',
  ];
  final clientA = RecordingClient(maxRequests: 200, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 200, inner: ctx.client);
  final deviceB = await _openDevice(ctx, _deviceB);
  final engineA = _engine(ctx, ctx.db, clientA, [todoSyncTable(ctx.db)]);
  final engineB = _engine(ctx, deviceB, clientB, [todoSyncTable(deviceB)]);
  try {
    final writer = _todos(ctx.db);
    final now = DateTime.now().toUtc();
    for (final (i, id) in ids.indexed) {
      await writer.insertAndEnqueue(
        Todo(id: id, title: 'Id #$i', updatedAt: now),
      );
    }
    await engineA.sync();

    // Every request named its id as one segment of the path.
    final misaddressed = <String>[];
    for (final request in clientA.requests) {
      if (request.method != 'PUT') continue;
      final segment = request.url.pathSegments.last;
      if (!ids.contains(segment)) misaddressed.add('PUT ${request.url}');
    }

    // Read back one by one.
    final unread = <String>[];
    for (final id in ids) {
      final response = await ctx.get(
        _entityUrl(ctx, 'todos', id),
        headers: ctx.authorization,
      );
      final body = response.statusCode == 200
          ? jsonDecode(response.body) as Map<String, dynamic>
          : null;
      if (body?['id'] != id) {
        unread.add('${_shown(id)}: ${response.statusCode} ${body?['id']}');
      }
    }

    // Another device pulls them.
    await engineB.sync();
    final onB = {
      for (final todo in await deviceB.select(deviceB.todos).get()) todo.id,
    };
    final missingOnB = [
      for (final id in ids)
        if (!onB.contains(id)) _shown(id),
    ];
    final strangersOnB = [
      for (final id in onB)
        if (!ids.contains(id)) _shown(id),
    ];

    // Deleted here, gone there.
    for (final id in ids) {
      await writer.writeAndEnqueueDelete(
        localWrite: () async =>
            (ctx.db.update(ctx.db.todos)..where((t) => t.id.equals(id))).write(
              TodosCompanion(deletedAtLocal: Value(DateTime.now().toUtc())),
            ),
        id: id,
      );
    }
    await engineA.sync();
    final deletes = [
      for (final response in clientA.responses)
        if (response.method == 'DELETE') response.status,
    ];
    await engineB.sync();
    final stillLiveOnB = [
      for (final todo in await deviceB.select(deviceB.todos).get())
        if (ids.contains(todo.id) && todo.deletedAt == null) _shown(todo.id),
    ];
    final left = (await ctx.db.outbox.take()).length;

    final evidence =
        '${ids.length} ids, the longest ${ids[1].length} characters. PUTs '
        'addressed elsewhere: ${misaddressed.length}'
        '${misaddressed.isEmpty ? '' : ' (${misaddressed.join('; ')})'}. '
        'Read back by id: ${ids.length - unread.length} of ${ids.length}'
        '${unread.isEmpty ? '' : ' (${unread.join('; ')})'}. Device B pulled '
        '${onB.length}: missing ${missingOnB.length}'
        '${missingOnB.isEmpty ? '' : ' (${missingOnB.join(', ')})'}, '
        'others ${strangersOnB.length}. DELETEs answered '
        '${deletes.isEmpty ? 'none' : deletes.join(', ')}; still live on B '
        '${stillLiveOnB.length}; left queued here $left.';
    return misaddressed.isEmpty &&
            unread.isEmpty &&
            missingOnB.isEmpty &&
            strangersOnB.isEmpty &&
            deletes.length == ids.length &&
            deletes.every((status) => status == 204 || status == 200) &&
            stillLiveOnB.isEmpty &&
            left == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail('An id did not survive the trip. $evidence');
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

// ---------------------------------------------------------------------------
// P36
// ---------------------------------------------------------------------------

/// P36: titles of every script — the server and another device hold them
/// code unit for code unit. Text a device cannot read back as it was written
/// is refused by the writer, naming the field: half an emoji (not valid
/// UTF-16: SQLite would store U+FFFD on every device while the server kept it
/// as sent), a NUL (`package:sqlite3` on the web reads the text back cut
/// there) and a byte order mark at the start (decoding UTF-8 drops it on
/// every device). One inside a title goes there and back.
Future<ScenarioOutcome> titlesGoThereAndBack(ScenarioContext ctx) async {
  // Refused here, by name, and so nowhere.
  const unreadable = {'half an emoji', 'NUL', 'BOM first'};
  final titles = <String, String>{
    'skin tone': '👍🏽 thumbs up',
    'joiners': '👨‍👩‍👧‍👦 a family',
    'Hebrew': 'שלום עולם',
    'Arabic': 'مرحبا بالعالم',
    'direction marks': 'mark\u200F RLM \u200E LRM \u202Eturned\u202C',
    'zero widths': 'zero\u200Bwidth\uFEFFBOM',
    'combining': 'cafe\u0301 and caf\u00e9',
    'controls': 'tab\there\nnew line\r',
    '255 units': '${'😀' * 127}x',
    'NUL': 'before\u0000after',
    'BOM first': '\uFEFFBOM first',
    'half an emoji': 'cut here \uD83D',
  };
  final clientA = RecordingClient(maxRequests: 60, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 60, inner: ctx.client);
  final deviceB = await _openDevice(ctx, _deviceB);
  final engineA = _engine(ctx, ctx.db, clientA, [todoSyncTable(ctx.db)]);
  final engineB = _engine(ctx, deviceB, clientB, [todoSyncTable(deviceB)]);
  try {
    final run = _uuid.v4().substring(0, 8);
    final idOf = {for (final name in titles.keys) name: 'edge-$run-$name'};
    final now = DateTime.now().toUtc();
    final refused = <String, Object>{};
    for (final MapEntry(key: name, value: title) in titles.entries) {
      try {
        await _todos(
          ctx.db,
        ).insertAndEnqueue(Todo(id: idOf[name]!, title: title, updatedAt: now));
      } on Object catch (error) {
        refused[name] = error;
      }
    }
    final stats = await engineA.sync();
    await engineB.sync();

    final server = await _serverRows(ctx, 'todos');
    final onA = {
      for (final todo in await ctx.db.select(ctx.db.todos).get())
        todo.id: todo.title,
    };
    final onB = {
      for (final todo in await deviceB.select(deviceB.todos).get())
        todo.id: todo.title,
    };
    final differences = <String>[];
    for (final MapEntry(key: name, value: title) in titles.entries) {
      final id = idOf[name]!;
      final there = server[id]?['title'] as String?;
      final here = onA[id];
      final elsewhere = onB[id];
      if (unreadable.contains(name)) {
        // Refused here: it must be nowhere.
        final sides = [
          if (there != null) 'server ${_units(there)}',
          if (here != null) 'this device ${_units(here)}',
          if (elsewhere != null) 'device B ${_units(elsewhere)}',
        ];
        if (sides.isNotEmpty) {
          differences.add('$name: written anyway — ${sides.join(', ')}');
        }
        continue;
      }
      final sides = [
        if (there != title) 'server ${_units(there)}',
        if (here != title) 'this device ${_units(here)}',
        if (elsewhere != title) 'device B ${_units(elsewhere)}',
      ];
      if (sides.isNotEmpty) {
        differences.add('$name: written ${_units(title)}, ${sides.join(', ')}');
      }
    }

    bool refusedByName(String name) => switch (refused[name]) {
      ArgumentError(name: 'title') => true,
      _ => false,
    };
    final refusals = [
      for (final name in unreadable)
        switch (refused[name]) {
          null => '$name NOT refused',
          final error => '$name refused here (${_firstSentence(error)})',
        },
    ];
    final refusedOthers = [
      for (final MapEntry(key: name, value: error) in refused.entries)
        if (!unreadable.contains(name)) '$name ($error)',
    ];
    final evidence =
        '${titles.length} titles. ${refusals.join('; ')}; '
        'others refused ${refusedOthers.length}'
        '${refusedOthers.isEmpty ? '' : ' (${refusedOthers.join('; ')})'}; '
        'sent ${stats.pushed}, errors ${stats.errors}. Different somewhere: '
        '${differences.length}'
        '${differences.isEmpty ? '' : ' — ${differences.join(' | ')}'}.';
    return unreadable.every(refusedByName) &&
            refusedOthers.isEmpty &&
            differences.isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A title came back other than it was written, or text a device '
            'cannot read back was not refused by name. $evidence',
          );
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

/// What [error] says up to its first full stop, the field named for an
/// [ArgumentError]: `title: has a NUL (U+0000) at index 6 of 12`.
String _firstSentence(Object error) {
  final text = error is ArgumentError
      ? '${error.name}: ${error.message}'
      : '$error';
  final end = text.indexOf('. ');
  return end < 0 ? text : text.substring(0, end);
}

// ---------------------------------------------------------------------------
// P37
// ---------------------------------------------------------------------------

/// P37: a note of 5 MB, sent and pulled whole.
Future<ScenarioOutcome> aBigNoteGoesThereAndBack(ScenarioContext ctx) async {
  final clientA = RecordingClient(maxRequests: 20, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 20, inner: ctx.client);
  final deviceB = await _openDevice(ctx, _deviceB);
  final engineA = _engine(ctx, ctx.db, clientA, [
    noteSyncTable(ctx.db),
  ], timeout: const Duration(seconds: 120));
  final engineB = _engine(ctx, deviceB, clientB, [
    noteSyncTable(deviceB),
  ], timeout: const Duration(seconds: 120));
  try {
    // Mostly ASCII, with a two-byte and a four-byte character in every line.
    const line = 'Edge round, a long note: ğüşıöç 🙂 lorem ipsum dolor sit.\n';
    final buffer = StringBuffer();
    while (buffer.length < edgeNoteBodyLength) {
      buffer.write(line);
    }
    final body = buffer.toString().substring(0, edgeNoteBodyLength);
    final bytes = utf8.encode(body).length;
    final note = Note(
      id: 'edge-${_uuid.v4()}',
      title: 'A 5 MB note',
      body: body,
      updatedAt: DateTime.now().toUtc(),
    );
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(noteSyncTable(ctx.db))
        .insertAndEnqueue(note);

    final push = Stopwatch()..start();
    final sent = await engineA.sync();
    push.stop();
    final pull = Stopwatch()..start();
    await engineB.sync();
    pull.stop();

    final arrived = await (deviceB.select(
      deviceB.notes,
    )..where((n) => n.id.equals(note.id))).getSingleOrNull();
    final requests = clientA.requests.where((r) => r.method == 'PUT').length;
    final same = arrived?.body == body;
    final evidence =
        'Body ${body.length} code units, $bytes bytes of UTF-8. Sent in '
        '$requests PUT, ${push.elapsedMilliseconds} ms (pushed '
        '${sent.pushed}, errors ${sent.errors}); pulled by device B in '
        '${pull.elapsedMilliseconds} ms: '
        '${arrived == null ? 'nothing arrived' : '${arrived.body?.length} code units, ${same ? 'identical' : 'different'}'}.';
    return sent.pushed == 1 && requests == 1 && same
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail('The note did not go there and back. $evidence');
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

// ---------------------------------------------------------------------------
// P38
// ---------------------------------------------------------------------------

/// P38: pages of ten thousand (cut by the server) and of one.
Future<ScenarioOutcome> pagesOfAnySize(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 200, inner: ctx.client);
  final large = _engine(ctx, ctx.db, client, [
    tagSyncTable(ctx.db),
  ], config: const SyncConfig(pageSize: edgeLargePage));
  SyncEngine<AppDatabase>? small;
  try {
    final run = _uuid.v4().substring(0, 8);
    await _simulate(ctx, 'seed', {
      'kind': CaseKinds.tags,
      'count': edgeSeededTags,
      'prefix': 'edge-$run-a',
      'device': 'LAB',
    });
    await large.sync();
    final largePages = client.requests
        .where((r) => r.method == 'GET' && r.url.path.endsWith('/tags'))
        .toList();
    final limits = {for (final r in largePages) r.url.queryParameters['limit']};
    final tokens = largePages
        .where((r) => r.url.queryParameters.containsKey('pageToken'))
        .length;
    final afterLarge = await ctx.db.select(ctx.db.tags).get();
    final largeIds = {for (final tag in afterLarge) tag.id};

    await _simulate(ctx, 'seed', {
      'kind': CaseKinds.tags,
      'count': edgeLateTags,
      'prefix': 'edge-$run-b',
      'device': 'LAB',
    });
    final before = client.requests.length;
    small = _engine(ctx, ctx.db, client, [
      tagSyncTable(ctx.db),
    ], config: const SyncConfig(pageSize: 1));
    final stats = await small.sync();
    final smallPages = client.requests
        .skip(before)
        .where((r) => r.method == 'GET' && r.url.path.endsWith('/tags'))
        .length;
    final afterSmall = await ctx.db.select(ctx.db.tags).get();
    final late = [
      for (final tag in afterSmall)
        if (tag.id.startsWith('edge-$run-b-')) tag.id,
    ];

    final evidence =
        '$edgeSeededTags tags pulled with pageSize $edgeLargePage: '
        '${largePages.length} request(s) (limit sent: ${limits.join(', ')}; '
        '$tokens with a page token), ${afterLarge.length} rows, '
        '${largeIds.length} distinct. Then $edgeLateTags more with pageSize '
        '1: $smallPages request(s), pulled ${stats.pulled}, '
        '${late.length} of them stored, ${afterSmall.length} rows in all.';
    return afterLarge.length == edgeSeededTags &&
            largeIds.length == edgeSeededTags &&
            late.length == edgeLateTags &&
            stats.pulled == edgeLateTags &&
            afterSmall.length == edgeSeededTags + edgeLateTags &&
            smallPages <= edgeLateTags + 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A row was lost or read twice at an odd page size. $evidence',
          );
  } finally {
    large.dispose();
    small?.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P39
// ---------------------------------------------------------------------------

/// P39: the server forgets this user's records; what each kind of local
/// state comes to.
Future<ScenarioOutcome> theServerForgets(ScenarioContext ctx) async {
  final clientA = RecordingClient(maxRequests: 80, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 40, inner: ctx.client);
  final deviceB = await _openDevice(ctx, _deviceB);
  final engineA = _engine(ctx, ctx.db, clientA, [todoSyncTable(ctx.db)]);
  final engineB = _engine(ctx, deviceB, clientB, [todoSyncTable(deviceB)]);
  try {
    final run = _uuid.v4().substring(0, 8);
    final writer = _todos(ctx.db);
    final now = DateTime.now().toUtc();
    final edited = 'edge-$run-edited';
    final deleted = 'edge-$run-deleted';
    final untouched = 'edge-$run-untouched';
    for (final id in [edited, deleted, untouched]) {
      await writer.insertAndEnqueue(Todo(id: id, title: id, updatedAt: now));
    }
    await engineA.sync();

    // The server forgets.
    final reset = await ctx.post(
      Uri.parse('${ctx.backendUrl}/reset'),
      headers: ctx.authorization,
    );

    final before = (await _localTodo(ctx.db, edited))!;
    await writer.replaceAndEnqueue(
      Todo(id: edited, title: 'Edited after the server forgot', updatedAt: now),
      baseUpdatedAt: before.updatedAt,
      changedFields: {'title'},
    );
    final deletedBefore = (await _localTodo(ctx.db, deleted))!;
    await writer.writeAndEnqueueDelete(
      localWrite: () async =>
          (ctx.db.update(
            ctx.db.todos,
          )..where((t) => t.id.equals(deleted))).write(
            TodosCompanion(deletedAtLocal: Value(DateTime.now().toUtc())),
          ),
      id: deleted,
      baseUpdatedAt: deletedBefore.updatedAt,
    );
    final requestsBefore = clientA.responses.length;
    final stats = await engineA.sync();
    final answers = [
      for (final response in clientA.responses.skip(requestsBefore))
        if (response.method != 'GET') '${response.method} ${response.status}',
    ];
    final left = (await ctx.db.outbox.take()).length;
    final server = await _serverRows(ctx, 'todos');
    await engineB.sync();
    final onB = {
      for (final todo in await deviceB.select(deviceB.todos).get()) todo.id,
    };
    final untouchedHere = await _localTodo(ctx.db, untouched) != null;

    await engineA.fullResync();
    final afterResync = await _localTodo(ctx.db, untouched) != null;
    await engineA.fullResync(clearData: true);
    final afterClear = {
      for (final todo in await ctx.db.select(ctx.db.todos).get())
        if (todo.deletedAt == null && todo.deletedAtLocal == null) todo.id,
    };

    final evidence =
        'Reset answered ${reset.statusCode}. The next sync: '
        '${answers.join(', ')} (pushed ${stats.pushed}, conflicts '
        '${stats.conflicts}, errors ${stats.errors}); $left left queued. The '
        'server then holds ${server.keys.where((id) => id.startsWith('edge-$run')).map(_shown).join(', ')}. '
        'Device B pulled ${onB.map(_shown).join(', ')}. The untouched record: '
        'here ${untouchedHere ? 'yes' : 'no'}, on the server '
        '${server.containsKey(untouched) ? 'yes' : 'no'}; after a full '
        'resync ${afterResync ? 'still here' : 'gone'}; after a full resync '
        'that clears the tables this device has '
        '${afterClear.isEmpty ? 'nothing' : afterClear.map(_shown).join(', ')}.';
    final serverIds = {
      for (final MapEntry(:key, :value) in server.entries)
        if (value['deleted_at'] == null) key,
    };
    return reset.statusCode == 200 &&
            stats.conflicts == 0 &&
            left == 0 &&
            serverIds.contains(edited) &&
            !serverIds.contains(deleted) &&
            !serverIds.contains(untouched) &&
            onB.contains(edited) &&
            !onB.contains(untouched) &&
            untouchedHere &&
            afterResync &&
            afterClear.length == 1 &&
            afterClear.contains(edited)
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'After the server forgot, a record went where it should not. '
            '$evidence',
          );
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

// ---------------------------------------------------------------------------
// P40
// ---------------------------------------------------------------------------

/// P40: versions the server cannot compare — from the future, not a date.
Future<ScenarioOutcome> anUnusableVersionIsRefused(ScenarioContext ctx) async {
  final id = 'edge-${_uuid.v4()}';
  final url = _entityUrl(ctx, 'todos', id);
  final headers = {...ctx.authorization, 'Content-Type': 'application/json'};
  Future<http.Response> put(Map<String, Object?> body) =>
      ctx.put(url, headers: headers, body: jsonEncode(body));

  final created = await put({'id': id, 'title': 'v1'});
  if (created.statusCode != 200 && created.statusCode != 201) {
    return ScenarioOutcome.fail(
      'Inconclusive: the record could not be created (${created.statusCode}).',
    );
  }
  final v1 = (jsonDecode(created.body) as Map<String, dynamic>)['updated_at'];
  final future = DateTime.parse('$v1')
      .add(const Duration(days: 1))
      .toUtc()
      .toIso8601String();

  final answers = <String, int>{};
  final writes = <String, String?>{};
  for (final (label, base) in [
    ('a day ahead', future),
    ('"not-a-date"', 'not-a-date'),
    ('12345', 12345),
  ]) {
    final response = await put({
      'id': id,
      'title': 'written with $label',
      '_baseUpdatedAt': base,
    });
    answers[label] = response.statusCode;
    final after = await _serverRows(ctx, 'todos');
    writes[label] = after[id]?['title'] as String?;
  }
  final deleted = await ctx.delete(
    url.replace(queryParameters: {'_baseUpdatedAt': 'not-a-date'}),
    headers: ctx.authorization,
  );
  final afterDelete = (await _serverRows(ctx, 'todos'))[id];
  answers['delete "not-a-date"'] = deleted.statusCode;

  bool refused(int status) => status == 409 || status == 400;
  final applied = [
    for (final MapEntry(key: label, value: status) in answers.entries)
      if (!refused(status)) '$label → $status',
  ];
  final evidence =
      'Created at $v1. Answers: ${answers.entries.map((e) => '${e.key} → ${e.value}').join(', ')}. '
      'The server\'s title after each: ${writes.entries.map((e) => '${e.key}: "${e.value}"').join(', ')}; '
      'after the delete it is ${afterDelete?['deleted_at'] == null ? 'live' : 'deleted'}.';
  return applied.isEmpty
      ? ScenarioOutcome.pass(evidence)
      : ScenarioOutcome.fail(
          'A write whose version the server cannot use was applied as if no '
          'version had been sent (${applied.join(', ')}). $evidence',
        );
}

// ---------------------------------------------------------------------------
// P41
// ---------------------------------------------------------------------------

/// P41: the backend holds a write past the client's timeout; the retry under
/// the same key and the held write make one write.
Future<ScenarioOutcome> aWriteAnsweredTooLate(ScenarioContext ctx) async {
  final client = RecordingClient(maxRequests: 30, inner: ctx.client);
  final engine = SyncEngine<AppDatabase>(
    db: ctx.db,
    transport: RestTransport(
      base: Uri.parse(ctx.backendUrl),
      token: ctx.bearer,
      client: client,
      maxRetries: 2,
      backoffMin: const Duration(milliseconds: 100),
      requestTimeout: edgeTimeout,
    ),
    tables: [todoSyncTable(ctx.db)],
  );
  try {
    // The first sync of a database is a full resync: done before the hook
    // is armed, so that the held request is the write.
    await engine.sync();
    final todo = Todo(
      id: 'edge-${_uuid.v4()}',
      title: 'Answered too late',
      updatedAt: DateTime.now().toUtc(),
    );
    await _todos(ctx.db).insertAndEnqueue(todo);
    await _simulate(ctx, 'delay', {
      'milliseconds': edgeHeldWrite.inMilliseconds,
      'requests': 1,
    });
    final sent = client.requests.length;
    final stats = await engine.sync(pullKinds: const {});
    final puts = client.requests
        .skip(sent)
        .where((r) => r.method == 'PUT')
        .toList();
    final keys = {for (final put in puts) put.headers['X-Idempotency-Key']};
    // The held write reaches the backend's handler after the retry did.
    await Future<void>.delayed(edgeHeldWrite + const Duration(seconds: 1));

    final local = (await _localTodo(ctx.db, todo.id))!;
    final server = (await _serverRows(ctx, 'todos'))[todo.id];
    final serverVersion = server == null
        ? null
        : DateTime.parse('${server['updated_at']}');
    final same =
        serverVersion != null &&
        serverVersion.isAtSameMomentAs(local.updatedAt);

    // The next edit is based on what this device holds.
    await _todos(ctx.db).replaceAndEnqueue(
      Todo(id: todo.id, title: 'Edited after', updatedAt: local.updatedAt),
      baseUpdatedAt: local.updatedAt,
      changedFields: {'title'},
    );
    final next = await engine.sync(pullKinds: const {});

    final evidence =
        'The write went out ${puts.length} time(s) under ${keys.length} '
        'key(s) (pushed ${stats.pushed}, conflicts ${stats.conflicts}, errors '
        '${stats.errors}). Afterwards this device holds '
        '${local.updatedAt.toIso8601String()}, the server '
        '${serverVersion?.toIso8601String() ?? 'nothing'} — '
        '${same ? 'the same version' : 'a different one'}. The next edit: '
        'pushed ${next.pushed}, conflicts ${next.conflicts}.';
    return puts.length >= 2 &&
            keys.length == 1 &&
            stats.pushed == 1 &&
            stats.conflicts == 0 &&
            same &&
            next.pushed == 1 &&
            next.conflicts == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A write the server answered too late was stored twice, or left '
            'this device on another version. $evidence',
          );
  } finally {
    engine.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// P42
// ---------------------------------------------------------------------------

/// P42: three devices of one user edit and delete one note in turn, two of
/// them offline.
Future<ScenarioOutcome> threeDevicesOfOneUser(ScenarioContext ctx) async {
  final deviceB = await _openDevice(ctx, _deviceB);
  final deviceC = await _openDevice(ctx, _deviceC);
  final clients = [
    for (var i = 0; i < 3; i++)
      RecordingClient(maxRequests: 80, inner: ctx.client),
  ];
  final databases = [ctx.db, deviceB, deviceC];
  final engines = [
    for (final (i, db) in databases.indexed)
      _engine(
        ctx,
        db,
        clients[i],
        [noteSyncTable(db)],
        tableConflictConfigs: {
          'notes': TableConflictConfig(
            strategy: ConflictStrategy.manual,
            resolver: (conflict) => resolveNoteConflict(conflict, log: (_) {}),
          ),
        },
      ),
  ];
  final [a, b, c] = engines;
  final [dbA, dbB, dbC] = databases;
  try {
    final run = _uuid.v4().substring(0, 8);
    final now = DateTime.now().toUtc();
    final edited = Note(
      id: 'edge-$run-edited',
      title: 'Title as written',
      body: 'Body as written',
      updatedAt: now,
    );
    final deleted = Note(
      id: 'edge-$run-deleted',
      title: 'Deleted on A',
      body: 'Body as written',
      updatedAt: now,
    );
    await _notes(dbA).insertAndEnqueue(edited);
    await _notes(dbA).insertAndEnqueue(deleted);
    await a.sync();
    await b.sync();
    await c.sync();

    // A edits the title and sends it; B and C, offline, edit on the
    // version before.
    final base = (await _localNote(dbA, edited.id))!.updatedAt;
    await _notes(dbA).replaceAndEnqueue(
      _note(edited, title: 'Title by A', updatedAt: base),
      baseUpdatedAt: base,
      changedFields: {'title'},
    );
    await a.sync();
    await _notes(dbB).replaceAndEnqueue(
      _note(edited, body: 'Body by B', updatedAt: base),
      baseUpdatedAt: base,
      changedFields: {'body'},
    );
    await _notes(dbC).replaceAndEnqueue(
      _note(edited, title: 'Title by C', updatedAt: base),
      baseUpdatedAt: base,
      changedFields: {'title'},
    );
    // A deletes the other note; B, offline, edits it.
    final deletedBase = (await _localNote(dbA, deleted.id))!.updatedAt;
    await _notes(dbA).writeAndEnqueueDelete(
      localWrite: () async =>
          (dbA.update(dbA.notes)..where((n) => n.id.equals(deleted.id))).write(
            NotesCompanion(deletedAtLocal: Value(DateTime.now().toUtc())),
          ),
      id: deleted.id,
      baseUpdatedAt: deletedBase,
    );
    await a.sync();
    await _notes(dbB).replaceAndEnqueue(
      _note(deleted, body: 'Kept by B', updatedAt: deletedBase),
      baseUpdatedAt: deletedBase,
      changedFields: {'body'},
    );

    final statsB = await b.sync();
    final statsC = await c.sync();
    await a.sync();
    await b.sync();

    String said(AppDatabase db, Note? note) => note == null
        ? 'nothing'
        : '"${note.title}" / "${note.body}"'
              '${note.deletedAt != null || note.deletedAtLocal != null ? ' (deleted)' : ''}';
    final server = await _serverRows(ctx, 'notes');
    final rows = <String, List<String>>{};
    for (final note in [edited, deleted]) {
      rows[note.id] = [
        for (final db in databases) said(db, await _localNote(db, note.id)),
        server[note.id] == null
            ? 'nothing'
            : '"${server[note.id]!['title']}" / "${server[note.id]!['body']}"'
                  '${server[note.id]!['deleted_at'] == null ? '' : ' (deleted)'}',
      ];
    }
    final agree = rows.values.every((sides) => sides.toSet().length == 1);
    final editedEnd = rows[edited.id]!.last;
    final deletedEnd = rows[deleted.id]!.last;
    final evidence =
        'B\'s sync: conflicts ${statsB.conflicts}, resolved '
        '${statsB.conflictsResolved}; C\'s: ${statsC.conflicts}, '
        '${statsC.conflictsResolved}. The edited note on A, B, C, the server: '
        '${rows[edited.id]!.join(' | ')}. The note A deleted and B edited: '
        '${rows[deleted.id]!.join(' | ')}.';
    return agree &&
            statsB.conflicts == 2 &&
            statsC.conflicts == 1 &&
            editedEnd == '"Title by C" / "Body by B"' &&
            deletedEnd == '"Deleted on A" / "Kept by B"'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The three devices did not end alike, or an edit was lost without '
            'a conflict. $evidence',
          );
  } finally {
    for (final engine in engines) {
      engine.dispose();
    }
    for (final client in clients) {
      client.close();
    }
    await _closeDevice(deviceB);
    await _closeDevice(deviceC);
  }
}

// ---------------------------------------------------------------------------
// P43
// ---------------------------------------------------------------------------

/// P43: B's conflict dialog stays open while A resolves the same conflict
/// (C-3 of the core review of 2026-09-27, deferred).
Future<ScenarioOutcome> aConflictAnsweredTwice(ScenarioContext ctx) async {
  final deviceB = await _openDevice(ctx, _deviceB);
  final clientA = RecordingClient(maxRequests: 40, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 40, inner: ctx.client);
  final dialog = Completer<void>();
  final askedB = <Conflict>[];
  var askedA = 0;
  ConflictResolution merged(Conflict conflict) {
    final merge = ConflictUtils.preservingMerge(
      conflict.localData,
      conflict.serverData,
      changedFields: conflict.changedFields,
    );
    return AcceptMerged(merge.data);
  }

  final engineA = _engine(
    ctx,
    ctx.db,
    clientA,
    [todoSyncTable(ctx.db)],
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      conflictResolver: (conflict) async {
        askedA++;
        return merged(conflict);
      },
    ),
  );
  final engineB = _engine(
    ctx,
    deviceB,
    clientB,
    [todoSyncTable(deviceB)],
    config: SyncConfig(
      conflictStrategy: ConflictStrategy.manual,
      conflictResolver: (conflict) async {
        askedB.add(conflict);
        // The dialog: open until the probe answers it.
        await dialog.future;
        return merged(conflict);
      },
    ),
  );
  try {
    final todo = Todo(
      id: 'edge-${_uuid.v4()}',
      title: 'As written',
      updatedAt: DateTime.now().toUtc(),
    );
    await _todos(ctx.db).insertAndEnqueue(todo);
    await engineA.sync();
    await engineB.sync();
    final v1 = (await _localTodo(ctx.db, todo.id))!.updatedAt;

    // Both edit the title on v1; a third device changes the description.
    await _todos(ctx.db).replaceAndEnqueue(
      _todo(todo, title: 'Title by A', updatedAt: v1),
      baseUpdatedAt: v1,
      changedFields: {'title'},
    );
    await _todos(deviceB).replaceAndEnqueue(
      _todo(todo, title: 'Title by B', updatedAt: v1),
      baseUpdatedAt: v1,
      changedFields: {'title'},
    );
    final third = await ctx.put(
      _entityUrl(ctx, 'todos', todo.id),
      headers: {
        ...ctx.authorization,
        'Content-Type': 'application/json',
        'X-Force-Update': 'true',
        'X-Device-Id': 'LAB',
      },
      body: jsonEncode({
        'id': todo.id,
        'title': 'As written',
        'description': 'Written by a third device',
        'completed': false,
        'priority': 3,
      }),
    );

    // B meets the conflict and asks; A resolves it meanwhile.
    final bSync = engineB.sync(pullKinds: const {});
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (askedB.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final statsA = await engineA.sync(pullKinds: const {});
    final afterA = (await _serverRows(ctx, 'todos'))[todo.id];
    dialog.complete();
    final statsB = await bSync;
    final end = (await _serverRows(ctx, 'todos'))[todo.id];

    final evidence =
        'The third device wrote ${third.statusCode}. A was asked $askedA '
        'time(s) and its resolution left "${afterA?['title']}" / '
        '"${afterA?['description']}" on the server (conflicts '
        '${statsA.conflicts}, resolved ${statsA.conflictsResolved}). B was '
        'asked ${askedB.length} time(s), against '
        '${askedB.map((c) => '"${c.serverData['title']}"').join(', ')}; its '
        'answer left "${end?['title']}" / "${end?['description']}" '
        '(conflicts ${statsB.conflicts}, resolved ${statsB.conflictsResolved}).';
    final aKept = end?['title'] == 'Title by A';
    final bAskedAgain =
        askedB.length >= 2 &&
        askedB.last.serverData['title'] == afterA?['title'];
    return askedB.isNotEmpty && (aKept || bAskedAgain)
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'B\'s answer wrote over A\'s resolution, which B never saw: '
            'the forced push carries no version. $evidence',
          );
  } finally {
    if (!dialog.isCompleted) dialog.complete();
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

// ---------------------------------------------------------------------------
// P44
// ---------------------------------------------------------------------------

/// P44: one id created on two devices, both offline.
Future<ScenarioOutcome> oneIdCreatedTwice(ScenarioContext ctx) async {
  final deviceB = await _openDevice(ctx, _deviceB);
  final clientA = RecordingClient(maxRequests: 40, inner: ctx.client);
  final clientB = RecordingClient(maxRequests: 40, inner: ctx.client);
  var asked = 0;
  SyncConfig config() => SyncConfig(
    conflictStrategy: ConflictStrategy.manual,
    conflictResolver: (_) async {
      asked++;
      return const DeferResolution();
    },
  );
  final engineA = _engine(ctx, ctx.db, clientA, [
    todoSyncTable(ctx.db),
  ], config: config());
  final engineB = _engine(ctx, deviceB, clientB, [
    todoSyncTable(deviceB),
  ], config: config());
  try {
    // Both have synced once: the full resync of a new database is done.
    await engineA.sync();
    await engineB.sync();
    final id = 'edge-${_uuid.v4().substring(0, 8)}-2026-10-02';
    final now = DateTime.now().toUtc();
    await _todos(ctx.db).insertAndEnqueue(
      Todo(id: id, title: 'The day, as A wrote it', updatedAt: now),
    );
    await _todos(deviceB).insertAndEnqueue(
      Todo(id: id, title: 'The day, as B wrote it', updatedAt: now),
    );

    final statsA = await engineA.sync();
    final statsB = await engineB.sync();
    await engineA.sync();
    final server = (await _serverRows(ctx, 'todos'))[id];
    final onA = await _localTodo(ctx.db, id);
    final queuedB = (await deviceB.outbox.take()).length;

    final evidence =
        'A sent its creation (pushed ${statsA.pushed}); B sent its own '
        '(pushed ${statsB.pushed}, conflicts ${statsB.conflicts}); asked '
        '$asked time(s); B has $queuedB left queued. The server holds '
        '"${server?['title']}"; A now shows "${onA?.title}".';
    return statsB.conflicts == 1 && server?['title'] == 'The day, as A wrote it'
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The second creation of the id replaced the first without a '
            'conflict: a creation carries no version. $evidence',
          );
  } finally {
    engineA.dispose();
    engineB.dispose();
    clientA.close();
    clientB.close();
    await _closeDevice(deviceB);
  }
}

// ---------------------------------------------------------------------------
// P45
// ---------------------------------------------------------------------------

/// P45: a search engine indexes while its database is pulled into, a page
/// at a time.
Future<ScenarioOutcome> indexingDuringAPull(ScenarioContext ctx) async {
  final clientA = RecordingClient(
    maxRequests: edgePulledTodos + 50,
    inner: ctx.client,
  );
  final clientB = RecordingClient(maxRequests: 100, inner: ctx.client);
  final device = ctx.openDatabase(_searchDevice);
  await resetScratchDatabase(device);
  final writer = _engine(ctx, ctx.db, clientA, [todoSyncTable(ctx.db)]);
  final reader = _engine(ctx, device, clientB, [
    todoSyncTable(device),
  ], config: const SyncConfig(pageSize: edgePullPage));
  final search = SearchEngine<AppDatabase>(
    db: device,
    config: appSearchConfig.copyWith(
      indexDebounce: const Duration(milliseconds: 20),
    ),
    tables: [device.todos],
  );
  final passes = <Duration>[];
  final failures = <String>[];
  final clock = Stopwatch()..start();
  final events = search.events.listen((event) {
    switch (event) {
      case IndexingCompleted():
        passes.add(clock.elapsed);
      case IndexingErrorEvent(:final error):
        failures.add('$error');
      case DocumentFailedEvent(:final error):
        failures.add('$error');
      default:
    }
  });
  try {
    await search.start(userId: ctx.user);
    final marker = 'edgemark${_uuid.v4().substring(0, 6)}';
    final run = _uuid.v4().substring(0, 8);
    final now = DateTime.now().toUtc();
    final todos = _todos(ctx.db);
    for (var i = 0; i < edgePulledTodos; i++) {
      await todos.insertAndEnqueue(
        Todo(id: 'edge-$run-$i', title: '$marker number $i', updatedAt: now),
      );
    }
    final pushed = await writer.sync();
    // A page every 40 ms or so: the index has time to run between them.
    await _simulate(ctx, 'delay', {
      'milliseconds': edgePageDelay.inMilliseconds,
      'requests': edgePulledTodos ~/ edgePullPage + 1,
    });

    final pullStarted = clock.elapsed;
    final pulled = await reader.sync();
    final pullEnded = clock.elapsed;
    final duringPull = passes
        .where((at) => at > pullStarted && at <= pullEnded)
        .length;
    await search.indexNow();
    final found = await search.search(
      SearchQuery(text: marker, limit: edgePulledTodos * 2),
    );
    final ids = {for (final hit in found.hits) hit.id};
    final pages = clientB.requests
        .where((r) => r.method == 'GET' && r.url.path.endsWith('/todos'))
        .length;
    final stored = (await device.select(device.todos).get()).length;

    final evidence =
        'Sent ${pushed.pushed} todos. Pulled ${pulled.pulled} in $pages '
        'request(s) of $edgePullPage, in '
        '${(pullEnded - pullStarted).inMilliseconds} ms (errors '
        '${pulled.errors}), $stored stored; ${passes.length} indexing '
        'pass(es), $duringPull of them during the pull. "$marker" finds '
        '${found.total}, ${ids.length} distinct; '
        '${failures.isEmpty ? 'no failure' : 'failures: ${failures.join('; ')}'}.';
    return pushed.pushed == edgePulledTodos &&
            duringPull > 0 &&
            pulled.pulled == edgePulledTodos &&
            pulled.errors == 0 &&
            stored == edgePulledTodos &&
            found.total == edgePulledTodos &&
            ids.length == edgePulledTodos &&
            failures.isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The index lost or doubled a row pulled while it indexed. '
            '$evidence',
          );
  } finally {
    await events.cancel();
    search.dispose();
    writer.dispose();
    reader.dispose();
    clientA.close();
    clientB.close();
    await resetScratchDatabase(device);
    await device.close();
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// A database of another device: opened as the lab opens a scenario's
/// databases, emptied of what an earlier run left.
Future<AppDatabase> _openDevice(ScenarioContext ctx, String name) async {
  final db = ctx.openDatabase(name);
  await _wipe(db);
  return db;
}

Future<void> _closeDevice(AppDatabase db) async {
  await _wipe(db);
  await db.close();
}

Future<void> _wipe(AppDatabase db) => wipeScratchDatabase(db);

SyncEngine<AppDatabase> _engine(
  ScenarioContext ctx,
  AppDatabase db,
  http.Client client,
  List<SyncableTable<dynamic>> tables, {
  SyncConfig config = const SyncConfig(),
  Map<String, TableConflictConfig>? tableConflictConfigs,
  Duration timeout = const Duration(seconds: 30),
}) => SyncEngine<AppDatabase>(
  db: db,
  transport: RestTransport(
    base: Uri.parse(ctx.backendUrl),
    token: ctx.bearer,
    client: client,
    // Probes fail fast and alike every time: no retries.
    maxRetries: 0,
    backoffMin: const Duration(milliseconds: 1),
    requestTimeout: timeout,
  ),
  tables: tables,
  config: config,
  tableConflictConfigs: tableConflictConfigs,
);

SyncEntityWriter<Todo, AppDatabase> _todos(AppDatabase db) =>
    SyncWriter<AppDatabase>(db).forTable(todoSyncTable(db));

SyncEntityWriter<Note, AppDatabase> _notes(AppDatabase db) =>
    SyncWriter<AppDatabase>(db).forTable(noteSyncTable(db));

Future<Todo?> _localTodo(AppDatabase db, String id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingleOrNull();

Future<Note?> _localNote(AppDatabase db, String id) =>
    (db.select(db.notes)..where((n) => n.id.equals(id))).getSingleOrNull();

Todo _todo(Todo todo, {String? title, required DateTime updatedAt}) => Todo(
  id: todo.id,
  title: title ?? todo.title,
  description: todo.description,
  completed: todo.completed,
  priority: todo.priority,
  updatedAt: updatedAt,
);

Note _note(
  Note note, {
  String? title,
  String? body,
  required DateTime updatedAt,
}) => Note(
  id: note.id,
  title: title ?? note.title,
  body: body ?? note.body,
  updatedAt: updatedAt,
);

/// The URL of [kind]/[id] on the backend: [id] one path segment, whatever
/// it holds, below whatever path the backend's URL has.
Uri _entityUrl(ScenarioContext ctx, String kind, String id) {
  final base = Uri.parse(ctx.backendUrl);
  return base.replace(
    pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      kind,
      id,
    ],
  );
}

/// Every record of [kind] the server holds for the probe's user, tombstones
/// too, by id.
Future<Map<String, Map<String, Object?>>> _serverRows(
  ScenarioContext ctx,
  String kind,
) async {
  final rows = <String, Map<String, Object?>>{};
  String? token;
  for (var page = 0; page < 50; page++) {
    final response = await ctx.get(
      Uri.parse('${ctx.backendUrl}/$kind').replace(
        queryParameters: {
          'updatedSince': '2000-01-01T00:00:00.000Z',
          'limit': '1000',
          'pageToken': ?token,
        },
      ),
      headers: ctx.authorization,
    );
    if (response.statusCode != 200) break;
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    for (final item in (body['items'] as List).cast<Map<String, dynamic>>()) {
      rows['${item['id']}'] = item.cast<String, Object?>();
    }
    token = body['nextPageToken'] as String?;
    if (token == null) break;
  }
  return rows;
}

/// Arms or runs one of the backend's `POST /simulate/<what>` hooks, for the
/// probe's user.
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

/// [id] as the evidence names it: the long one by its length.
String _shown(String id) =>
    id.length > 40 ? '${id.substring(0, 12)}… (${id.length} characters)' : id;

/// [text] as code units, where it is not plain ASCII.
String _units(String? text) {
  if (text == null) return 'nothing';
  final unusual = text.codeUnits.any((unit) => unit < 0x20 || unit > 0x7E);
  if (!unusual) return '"$text"';
  final units = text.codeUnits.length > 12
      ? '${text.codeUnits.take(6).map(_hex).join(' ')} … '
            '${text.codeUnits.skip(text.codeUnits.length - 4).map(_hex).join(' ')}'
      : text.codeUnits.map(_hex).join(' ');
  return '${text.length} units [$units]';
}

String _hex(int unit) => unit.toRadixString(16).padLeft(4, '0');
