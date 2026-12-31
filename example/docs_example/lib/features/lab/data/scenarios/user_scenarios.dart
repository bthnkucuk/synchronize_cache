import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/todos/cubit/todo_form_cubit.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncStats, TransportException;
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:search_engine/search_engine.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// What users must be able to rely on when they share a device, each checked
/// by switching between made-up users through the app's own session switch,
/// against the real backend.
///
/// Each run gets a [UserLab] from [openLab] — on the platform's storage by
/// default, like the app's databases; a test passes one on a directory of
/// its own. A scenario of two devices opens a second one (`SCENARIO2`), a
/// scenario of live updates one whose sessions follow `/ws`.
List<Scenario> userScenarios({UserLabOpener openLab = openUserLab}) => [
  Scenario(
    id: 'U1',
    title: 'Another user\'s rows are neither visible nor searchable',
    expectation:
        'After switching from alice to bob, none of alice\'s todos and notes '
        'is listed or found by a search on bob\'s side — not even after he '
        'pulls — and none of bob\'s is on alice\'s after switching back.',
    run: (ctx) => _usersDoNotSeeEachOther(openLab(ctx)),
  ),
  Scenario(
    id: 'U2',
    title: 'A change waits for its own user',
    expectation:
        'A change bob makes offline stays queued while alice is signed in, '
        'online: her sync does not send it and the server never sees it '
        'under her name. Back to bob, it is sent.',
    run: (ctx) => _queuedChangeWaitsForItsUser(openLab(ctx)),
  ),
  Scenario(
    id: 'U3',
    title: 'Switching back costs no pull',
    expectation:
        'Switching back to alice shows her rows and her search results at '
        'once: the switch signs bob out and her in, and pulls nothing, '
        'because her database was kept.',
    run: (ctx) => _switchingBackNeedsNoPull(openLab(ctx)),
  ),
  Scenario(
    id: 'U4',
    title: 'An expired or missing token does not park anything',
    expectation:
        'With the token signed out on the server, the push is refused with '
        '401 and the same request is sent again at once with a new token — '
        'the transport renews it (RestTransport.refreshToken) — so the '
        'queued change goes out in that sync, never charged an attempt, and '
        'nothing is left queued. A pull without any token is refused with '
        '401.',
    run: (ctx) => _expiredTokenIsRecoverable(openLab(ctx)),
  ),
  Scenario(
    id: 'U5',
    title: 'Attachments are as private as their notes',
    expectation:
        'Bob cannot download the attachment of alice\'s note (404), and '
        'the text of it — which alice\'s index found — never appears in '
        'his.',
    run: (ctx) => _attachmentsArePerUser(openLab(ctx)),
  ),
  // App review 2026-09-28 §2 #14: a switch waited for the sync under way,
  // and — with a run the service lost track of — for thirty seconds.
  Scenario(
    id: 'U6',
    title: 'Switching user while a slow sync runs',
    expectation:
        'With the server taking a while to answer alice\'s push, a switch to '
        'bob waits for that run and no longer — not the thirty seconds a '
        'lost run cost — and then shows bob\'s data only; alice\'s change '
        'is on the server, as hers.',
    run: (ctx) => _switchDuringASlowRun(openLab(ctx)),
  ),
  // QA round 2, Part 2 "Sessions and devices" (SD-2, SD-3), and the labs
  // round's (U7–U12).
  Scenario(
    id: 'SD-2',
    title: 'Forgetting a user with changes never sent',
    expectation:
        'Before the forget, what was never sent is counted — a new todo and '
        'an edit: what the forget dialog has to name. After it the server '
        'is unchanged — the sent todo as it was sent, the new one unknown — '
        'and the database is gone: opened again, it holds nothing.',
    run: (ctx) => _forgetWithUnsentChanges(openLab(ctx)),
  ),
  Scenario(
    id: 'SD-3',
    title: 'Signing out while a slow push fails',
    expectation:
        'A push that takes 1.5 s and is refused 503 twice is under way when '
        'alice is signed out for bob: the switch waits for it, and no '
        'request for her change is made after it — none under bob\'s token, '
        'and no retry of her closed engine. Back as alice, the change is '
        'still queued and her sync sends it.',
    run: (ctx) => _signOutDuringASlowPush(openLab(ctx)),
  ),
  Scenario(
    id: 'U7',
    title: 'A token that expires while an edit is open',
    expectation:
        'With a todo\'s edit form open and a new title typed, the server '
        'forgets the token: the next sync meets 401 and renews it once, the '
        'form keeps its draft through it, and the saved edit goes out with '
        'the new token.',
    run: (ctx) => _tokenExpiresWhileEditing(openLab(ctx)),
  ),
  Scenario(
    id: 'U8',
    title: 'One user on two devices changes the same records',
    expectation:
        'alice renames a tag and counts on both devices. The first device '
        'to send wins the tag (serverWins: the second\'s rename is dropped) '
        'and the tally merges both counts (merge); after a pull both '
        'devices hold the same tag and the same tally.',
    run: (ctx) => _sameUserOnTwoDevices(ctx, openLab),
  ),
  Scenario(
    id: 'U9',
    title: 'Switching A → B → A leaves nothing of the closed sessions running',
    expectation:
        'With live updates on, three switches open three sockets and close '
        'two: only the session on screen listens. No request carries the '
        'token of a session after it closed — no pull, no wake — in the '
        'second after the last switch.',
    run: (ctx) => _rapidSwitching(ctx, openLab),
  ),
  Scenario(
    id: 'U10',
    title: 'A user forgotten while their sync runs',
    expectation:
        'Forgetting alice while her slow push is under way waits for the '
        'run, which ends — her change on the server — and nothing is sent '
        'with her token afterwards; her database is gone.',
    run: (ctx) => _forgetDuringASync(openLab(ctx)),
  ),
  Scenario(
    id: 'U11',
    title: 'A renewal on one device leaves the other device\'s token alone',
    expectation:
        'alice is signed in on two devices. The server forgets the first '
        'device\'s token: its sync meets 401 and renews; the second '
        'device\'s sync goes through with its own token, never 401.',
    run: (ctx) => _renewalIsPerDevice(ctx, openLab),
  ),
  Scenario(
    id: 'U12',
    title: 'Forgotten on one device, kept on the other and on the server',
    expectation:
        'Forgetting alice on one device deletes her database there only: '
        'the other device still lists her todos, the server still has '
        'them, and signing in again brings them back with one pull.',
    run: (ctx) => _forgetIsPerDevice(ctx, openLab),
  ),
];

/// Opens a scenario device: [UserLab.open] on the platform's storage, or a
/// test's own. [device] names a second device of the run; with
/// [liveUpdates] its sessions follow the backend's `/ws`.
typedef UserLabOpener = UserLab Function(
  ScenarioContext ctx, {
  String device,
  bool liveUpdates,
});

/// [UserLab.open], as the lab opens it.
UserLab openUserLab(
  ScenarioContext ctx, {
  String device = UserLab.deviceId,
  bool liveUpdates = false,
}) => UserLab.open(ctx, device: device, liveUpdates: liveUpdates);

/// The second device of a scenario of two.
const _secondDevice = '${UserLab.deviceId}2';

/// A word nothing else contains, so a search for it finds exactly the rows
/// that were written with it.
String _word(String stem) => '$stem${_uuid.v4().substring(0, 6)}';

/// What [session] shows and finds for [word]: the ids of the listed todos
/// and notes whose title has it, and the ids a search for it returns.
Future<({Set<String> listed, Set<String> found})> _sees(
  Session session,
  String word,
) async {
  final todos = await session.todos.getAll();
  final notes = await session.notes.getAll();
  final results = await session.search.search(SearchQuery(text: word));
  return (
    listed: {
      for (final todo in todos)
        if (todo.title.contains(word)) todo.id,
      for (final note in notes)
        if (note.title.contains(word)) note.id,
    },
    found: {for (final hit in results.hits) hit.id},
  );
}

// ---------------------------------------------------------------------------
// U1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _usersDoNotSeeEachOther(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    final hers = _word('ambar');
    final his = _word('berk');

    var session = await lab.switchTo(alice);
    final aliceRows = {
      (await session.todos.create(title: 'Todo $hers')).id,
      (await session.notes.create(title: 'Note $hers')).id,
    };
    await session.sync.service.sync();
    await session.search.indexNow();
    final aliceBefore = await _sees(session, hers);

    session = await lab.switchTo(bob);
    // A full pull of everything that is bob's: alice's rows must not be in
    // it, and his database never had them.
    await session.sync.service.sync();
    await session.search.indexNow();
    final bobOnHers = await _sees(session, hers);
    final bobRows = {
      (await session.todos.create(title: 'Todo $his')).id,
      (await session.notes.create(title: 'Note $his')).id,
    };
    await session.sync.service.sync();
    await session.search.indexNow();

    session = await lab.switchTo(alice);
    await session.sync.service.sync();
    await session.search.indexNow();
    final aliceOnHis = await _sees(session, his);
    final aliceAfter = await _sees(session, hers);

    final evidence =
        'alice listed ${aliceBefore.listed.length} and found '
        '${aliceBefore.found.length} of her 2 rows; bob, after a pull, '
        'listed ${bobOnHers.listed.length} and found '
        '${bobOnHers.found.length} of hers; back as alice: '
        '${aliceAfter.listed.length} listed and ${aliceAfter.found.length} '
        'found of hers, ${aliceOnHis.listed.length} listed and '
        '${aliceOnHis.found.length} found of bob\'s 2.';

    final separated =
        aliceBefore.listed.containsAll(aliceRows) &&
        aliceBefore.found.containsAll(aliceRows) &&
        bobOnHers.listed.isEmpty &&
        bobOnHers.found.isEmpty &&
        aliceOnHis.listed.intersection(bobRows).isEmpty &&
        aliceOnHis.found.intersection(bobRows).isEmpty &&
        aliceAfter.listed.containsAll(aliceRows) &&
        aliceAfter.found.containsAll(aliceRows);
    return separated
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail('One user saw the other\'s rows. $evidence');
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _queuedChangeWaitsForItsUser(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');

    var session = await lab.switchTo(bob);
    // A fresh database starts with a full pull; have it while online.
    await session.sync.service.sync();
    session.sync.network.online = false;
    final todo = await session.todos.create(title: 'Written offline by bob');
    await session.sync.service.sendNow();
    final queuedOffline = (await session.db.outbox.take()).length;
    // The switch is the device's, and alice's sync has to be able to send
    // for its sending nothing of bob's to mean anything.
    session.sync.network.online = true;

    session = await lab.switchTo(alice);
    final path = '/todos/${todo.id}';
    final writesBefore = lab.client.count('PUT', path);
    final aliceStats = await session.sync.service.sync();
    final aliceWrites = lab.client.count('PUT', path) - writesBefore;
    final asAlice = (await lab.getAs(alice, path)).statusCode;
    final beforeBob = (await lab.getAs(bob, path)).statusCode;

    session = await lab.switchTo(bob);
    final stillQueued = (await session.db.outbox.take()).length;
    final bobStats = await session.sync.service.sync();
    final asBob = (await lab.getAs(bob, path)).statusCode;
    final asAliceAfter = (await lab.getAs(alice, path)).statusCode;

    final evidence =
        'Queued on bob\'s side while offline: $queuedOffline. Alice\'s '
        'sync pushed ${aliceStats.pushed} and sent $aliceWrites request(s) '
        'for bob\'s todo; the server answered $asAlice to alice and '
        '$beforeBob to bob. Back as bob: $stillQueued still queued, his '
        'sync pushed ${bobStats.pushed}; now the server answers $asBob to '
        'bob and $asAliceAfter to alice.';

    final waited =
        queuedOffline == 1 &&
        aliceWrites == 0 &&
        aliceStats.pushed == 0 &&
        asAlice == 404 &&
        beforeBob == 404 &&
        stillQueued == 1 &&
        bobStats.pushed == 1 &&
        asBob == 200 &&
        asAliceAfter == 404;
    return waited
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail('Bob\'s change did not wait for bob. $evidence');
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _switchingBackNeedsNoPull(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    final hers = _word('kestane');

    var session = await lab.switchTo(alice);
    final todo = await session.todos.create(title: 'Todo $hers');
    await session.sync.service.sync();
    await session.search.indexNow();
    await lab.switchTo(bob);

    final before = lab.client.requests.length;
    session = await lab.switchTo(alice);
    final seen = await _sees(session, hers);
    final requests = lab.client.requests.skip(before).toList();
    final pulls = requests
        .where(
          (r) =>
              r.method == 'GET' &&
              (r.url.path.endsWith('/todos') || r.url.path.endsWith('/notes')),
        )
        .length;

    final evidence =
        'Requests during the switch back: '
        '${requests.map((r) => '${r.method} ${r.url.path}').join(', ')}'
        ' ($pulls pull(s)). Database ${session.databaseName}: '
        '${seen.listed.contains(todo.id) ? 'lists' : 'does not list'} her '
        'todo, the search ${seen.found.contains(todo.id) ? 'finds' : 'does '
                  'not find'} it.';

    return pulls == 0 &&
            seen.listed.contains(todo.id) &&
            seen.found.contains(todo.id) &&
            session.databaseName == lab.device.databaseNameFor(alice)
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Switching back had to pull, or lost her data. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U4
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _expiredTokenIsRecoverable(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final session = await lab.switchTo(alice);
    await session.sync.service.sync();
    final todo = await session.todos.create(title: 'Queued before expiry');

    // The server forgets the token: an expired one, as far as the app can
    // tell.
    final expired = session.credentials.token!;
    await lab.auth.logout(expired);

    final mark = lab.client.responses.length;
    final stats = await session.sync.service.sync();
    final answers = lab.client.responses
        .skip(mark)
        .where((r) => r.url.path.startsWith('/todos'))
        .map((r) => '${r.method} ${r.status}')
        .toList();
    final renewed = session.credentials.token != expired;
    final left = (await session.db.outbox.take())
        .where((op) => op.id == todo.id)
        .length;

    // No token at all: a transport that sends none, and has none to renew.
    int? missing;
    try {
      await RestTransport(
        base: lab.backendUrl,
        token: () async => '',
        client: lab.client,
        maxRetries: 0,
      ).pull(kind: 'todos', updatedSince: DateTime.utc(2000), pageSize: 1);
    } on TransportException catch (e) {
      missing = e.statusCode;
    }

    final evidence =
        'With the signed-out token, the requests of the sync answered: '
        '${answers.join(', ')}. Signed in again: $renewed; the sync pushed '
        '${stats.pushed}, with ${stats.errors} error(s), and left $left '
        'queued. A pull with no token at all: $missing.';

    // The refused push is sent again, once, with the new token — in the
    // same sync.
    final put401 = answers.indexOf('PUT 401');
    final recovered =
        put401 != -1 &&
        answers.skip(put401 + 1).contains('PUT 200') &&
        !answers.contains('GET 401') &&
        renewed &&
        stats.pushed == 1 &&
        stats.errors == 0 &&
        left == 0 &&
        missing == 401;
    return recovered
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A refused token cost the change, or signing in again did not '
            'get it through at once. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _attachmentsArePerUser(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    final secret = _word('zeytin');

    var session = await lab.switchTo(alice);
    final note = await session.notes.create(title: 'Interview notes');
    await session.sync.service.sync();
    await lab.simulate('attach', {
      'id': note.id,
      'text': 'The transcript mentions $secret twice.',
      'user': alice,
    });
    // The pull brings the address; the index downloads the text with her
    // token.
    await session.sync.service.getChanges();
    await session.search.indexNow();
    final aliceFound = (await _sees(session, secret)).found;

    session = await lab.switchTo(bob);
    final download = await lab.getAs(bob, '/attachments/${note.id}');
    await session.sync.service.sync();
    await session.search.indexNow();
    final bobFound = (await _sees(session, secret)).found;
    final bobState = await session.search.watchIndexState().first;

    final evidence =
        'Alice\'s index found her note by the attachment text: '
        '${aliceFound.contains(note.id)}. Bob\'s download of it: '
        '${download.statusCode}; his search for the text: '
        '${bobFound.length} hit(s); his index: $bobState.';

    return aliceFound.contains(note.id) &&
            download.statusCode == 404 &&
            bobFound.isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail('Alice\'s attachment reached bob. $evidence');
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U6
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _switchDuringASlowRun(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    var session = await lab.switchTo(alice);
    await session.sync.service.sync();
    final hers = _word('yolda');
    final todo = await session.todos.create(title: 'Todo $hers');

    // Her next request takes a moment: the push of the sync below.
    await lab.simulate('delay', {
      'milliseconds': 1500,
      'requests': 1,
      'user': alice,
    });
    final run = session.sync.service.sync().then<Object?>(
      (stats) => stats,
      onError: (Object error) => error,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final watch = Stopwatch()..start();
    session = await lab.switchTo(bob);
    watch.stop();
    await run;

    final onServer = await lab.getAs(alice, '/todos/${todo.id}');
    final bobsTitles = [for (final t in await session.todos.getAll()) t.title];
    final evidence =
        'The switch took ${watch.elapsedMilliseconds} ms; the server answers '
        'alice\'s todo with ${onServer.statusCode}; bob lists '
        '${bobsTitles.length} todo(s)'
        '${bobsTitles.any((t) => t.contains(hers)) ? ', hers among them' : ''}.';
    final passed =
        watch.elapsed < const Duration(seconds: 10) &&
        onServer.statusCode == 200 &&
        !bobsTitles.any((title) => title.contains(hers));
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The switch waited too long, lost her change, or showed it to '
            'him. $evidence',
          );
  } finally {
    await lab.close();
  }
}

/// How long a scenario waits for what a closed session may have left
/// running — a scheduled retry, a wake, a reconnect — to show itself.
const _afterglow = Duration(seconds: 1);

/// What [db] holds that was never sent, in words: `1 new todo, 1 edited
/// todo` — what a dialog that forgets its user has to name.
Future<({int total, String words})> _unsent(AppDatabase db) async {
  final entries = await db.outbox.getEntries();
  final counts = <String, int>{};
  for (final entry in entries) {
    final what = switch (entry) {
      _ when entry.isDelete => 'deleted',
      _ when entry.baseUpdatedAt == null => 'new',
      _ => 'edited',
    };
    final noun = entry.kind.endsWith('s')
        ? entry.kind.substring(0, entry.kind.length - 1)
        : entry.kind;
    counts['$what $noun'] = (counts['$what $noun'] ?? 0) + 1;
  }
  return (
    total: entries.length,
    words: counts.isEmpty
        ? 'nothing'
        : [for (final MapEntry(:key, :value) in counts.entries) '$value $key']
              .join(', '),
  );
}

/// What [lab]'s database of [userId] holds after they are gone: rows and
/// queued changes of the todos — opened again, counted, and dropped again.
Future<({int todos, int queued})> _leftOf(UserLab lab, String userId) async {
  final db = lab.openDatabaseOf(userId);
  try {
    return (
      todos: (await db.select(db.todos).get()).length,
      queued: (await db.outbox.getEntries()).length,
    );
  } finally {
    await db.close();
    await lab.dropDatabase(userId);
  }
}

// ---------------------------------------------------------------------------
// SD-2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _forgetWithUnsentChanges(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final session = await lab.switchTo(alice);
    await session.sync.service.sync();
    final sent = await session.todos.create(title: 'Sent before');
    await session.sync.service.sync();

    // Offline: a new todo and an edit of the sent one, never sent.
    session.sync.network.online = false;
    final unsent = await session.todos.create(title: 'Never sent');
    await session.todos.update(sent, title: 'Edited, never sent');
    final named = await _unsent(session.db);
    session.sync.network.online = true;

    await lab.sessions.forget(alice);
    final sentThere = await lab.getAs(alice, '/todos/${sent.id}');
    final unsentThere = await lab.getAs(alice, '/todos/${unsent.id}');
    final sentTitle = sentThere.statusCode == 200
        ? (jsonDecode(sentThere.body) as Map)['title']
        : null;
    final left = await _leftOf(lab, alice);

    final evidence =
        'Before the forget: ${named.total} change(s) never sent — '
        '${named.words}: what the dialog has to name. After it the server '
        'answers ${sentThere.statusCode} for the sent todo (“$sentTitle”) '
        'and ${unsentThere.statusCode} for the new one; her database, '
        'opened again, holds ${left.todos} todo(s) and ${left.queued} '
        'queued change(s).';
    return named.total == 2 &&
            named.words == '1 new todo, 1 edited todo' &&
            sentThere.statusCode == 200 &&
            sentTitle == 'Sent before' &&
            unsentThere.statusCode == 404 &&
            left.todos == 0 &&
            left.queued == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The forget sent what was never sent, or left the database '
            'behind. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// SD-3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _signOutDuringASlowPush(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    var session = await lab.switchTo(alice);
    await session.sync.service.sync();
    final todo = await session.todos.create(title: 'Slow to send');
    final path = '/todos/${todo.id}';

    // Her next request takes 1.5 s, and both attempts of the push are
    // refused 503: a slow server that gives up.
    await lab.simulate('delay', {
      'milliseconds': 1500,
      'requests': 1,
      'user': alice,
    });
    await lab.simulate('fail_writes', {
      'status': 503,
      'requests': 2,
      'id': todo.id,
      'user': alice,
    });
    final run = session.sync.service.sendNow().then<Object?>(
      (stats) => stats,
      onError: (Object error) => error,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final watch = Stopwatch()..start();
    session = await lab.switchTo(bob);
    watch.stop();
    final bobToken = session.credentials.token ?? '';
    await run;
    final mark = lab.client.requests.length;
    await Future<void>.delayed(_afterglow * 2);
    final afterSwitch = [
      for (final request in lab.client.requests.skip(mark))
        if (request.url.path == path) request,
    ];
    final underBob = [
      for (final request in lab.client.requests)
        if (request.url.path == path &&
            UserLab.userOf(request, {bobToken: bob}) == bob)
          request,
    ];

    session = await lab.switchTo(alice);
    final queued = (await session.db.outbox.getEntries()).length;
    final tokenBack = session.credentials.token ?? '';
    final before = lab.client.responses.length;
    final stats = await session.sync.service.sync();
    final put = [
      for (final (i, response) in lab.client.responses.skip(before).indexed)
        if (response.method == 'PUT' && response.url.path == path)
          (status: response.status, index: before + i),
    ];
    final onServer = (await lab.getAs(alice, path)).statusCode;
    final putToken = put.isEmpty
        ? null
        : UserLab.userOf(
            lab.client.requests.lastWhere(
              (r) => r.method == 'PUT' && r.url.path == path,
            ),
            {tokenBack: alice},
          );

    final evidence =
        'Her push was slow (1.5 s) and refused 503 twice; the switch to bob '
        'waited ${watch.elapsedMilliseconds} ms for it. In the '
        '${(_afterglow * 2).inSeconds} s after it: ${afterSwitch.length} '
        'request(s) for her todo, ${underBob.length} of them ever under '
        'bob\'s token. Back as alice: $queued queued; her sync pushed '
        '${stats.pushed} (${[for (final p in put) 'PUT ${p.status}'].join(', ')} '
        '${putToken == alice ? 'under her token' : 'under another token'}); '
        'the server answers her $onServer.';
    return afterSwitch.isEmpty &&
            underBob.isEmpty &&
            queued == 1 &&
            stats.pushed == 1 &&
            put.isNotEmpty &&
            put.last.status == 200 &&
            putToken == alice &&
            onServer == 200
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Her change went out under another user, went on after she was '
            'gone, or was lost. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U7
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _tokenExpiresWhileEditing(UserLab lab) async {
  final drafts = DemoDrafts();
  TodoFormCubit? form;
  try {
    final alice = lab.newUser('alice');
    final session = await lab.switchTo(alice);
    final todo = await session.todos.create(title: 'Book the ferry');
    await session.sync.service.sync();

    // The edit form is open, and a new title typed: a draft.
    const typed = 'Book the ferry for Friday';
    final tab = '/app/todos/${todo.id}';
    form = TodoFormCubit(
      todos: session.todos,
      todo: todo,
      drafts: drafts,
      tabId: tab,
    );
    form.title.text = typed;

    // The server forgets the token meanwhile.
    final expired = session.credentials.token!;
    await lab.auth.logout(expired);
    final mark = lab.client.responses.length;
    await session.sync.service.getChanges();
    final answers = [
      for (final response in lab.client.responses.skip(mark))
        if (response.method == 'GET') response.status,
    ];
    final signIns = [
      for (final response in lab.client.responses.skip(mark))
        if (response.url.path == '/auth/login') response,
    ].length;
    final renewed = session.credentials.token != expired;
    final kept = form.value.values.title == typed && drafts.of(tab) != null;

    final saved = await form.save();
    final stats = await session.sync.service.sendNow();
    final onServer = await lab.getAs(alice, '/todos/${todo.id}');
    final title = onServer.statusCode == 200
        ? (jsonDecode(onServer.body) as Map)['title']
        : null;

    final evidence =
        'The form held “$typed”. With the token forgotten, the pull of every '
        'kind answered ${answers.where((s) => s == 401).length} × 401 and '
        '${answers.where((s) => s == 200).length} × 200, with $signIns '
        'sign-in(s) between; renewed: $renewed. '
        'The form still held its draft: $kept. Saved: $saved; sent: '
        '${stats.pushed}; the server has “$title”.';
    return answers.contains(401) &&
            answers.contains(200) &&
            signIns == 1 &&
            renewed &&
            kept &&
            saved &&
            stats.pushed == 1 &&
            title == typed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The renewal cost the draft, or the edit did not go out. '
            '$evidence',
          );
  } finally {
    await form?.close();
    await drafts.close();
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U8
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _sameUserOnTwoDevices(
  ScenarioContext ctx,
  UserLabOpener openLab,
) async {
  final one = openLab(ctx);
  final two = openLab(ctx, device: _secondDevice);
  try {
    final alice = one.newUser('alice');
    two.knows(alice);
    final a = await one.switchTo(alice);
    await a.sync.service.sync();
    final tagId = a.cases.tagId('work');
    await a.cases.addTag('work', id: tagId);
    await a.cases.ensureCounter();
    await a.sync.service.sync();
    final b = await two.switchTo(alice);
    await b.sync.service.sync();

    Future<Tag> tagOf(Session session) => (session.db.select(
      session.db.tags,
    )..where((t) => t.id.equals(tagId))).getSingle();
    Future<Counter> tallyOf(Session session) => (session.db.select(
      session.db.counters,
    )..where((c) => c.id.equals(a.cases.tallyId))).getSingle();

    await a.cases.renameTag(await tagOf(a), 'office');
    await a.cases.increment();
    await b.cases.renameTag(await tagOf(b), 'desk');
    await b.cases.increment();

    final first = await a.sync.service.sync();
    final second = await b.sync.service.sync();
    await a.sync.service.sync();

    final (tagA, tagB) = (await tagOf(a), await tagOf(b));
    final (tallyA, tallyB) = (await tallyOf(a), await tallyOf(b));
    String slots(Counter c) => [
      for (final MapEntry(:key, :value)
          in (c.counts.entries.toList()
            ..sort((x, y) => x.key.compareTo(y.key))))
        '$key $value',
    ].join(' · ');

    final evidence =
        'The first device sent first (${first.pushed} pushed, '
        '${first.conflicts} conflicts); the second met ${second.conflicts} '
        'conflict(s) and settled ${second.conflictsResolved}. tags '
        '(serverWins): “${tagA.name}” on the first, “${tagB.name}” on the '
        'second. counters (merge): ${slots(tallyA)} on the first, '
        '${slots(tallyB)} on the second.';
    return first.conflicts == 0 &&
            second.conflicts == 2 &&
            second.conflictsResolved == 2 &&
            tagA.name == 'office' &&
            tagB.name == 'office' &&
            slots(tallyA) == '${UserLab.deviceId} 1 · $_secondDevice 1' &&
            slots(tallyB) == slots(tallyA)
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The two devices do not agree, or a strategy did not settle its '
            'table\'s conflict. $evidence',
          );
  } finally {
    await two.close();
    await one.close();
  }
}

// ---------------------------------------------------------------------------
// U9
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _rapidSwitching(
  ScenarioContext ctx,
  UserLabOpener openLab,
) async {
  final lab = openLab(ctx, liveUpdates: true);
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    final requests = lab.client.requests;

    final watch = Stopwatch()..start();
    final first = await lab.switchTo(alice);
    final firstToken = first.credentials.token ?? '';
    final second = await lab.switchTo(bob);
    final firstClosedAt = requests.length;
    final bobToken = second.credentials.token ?? '';
    final third = await lab.switchTo(alice);
    final bobClosedAt = requests.length;
    watch.stop();
    await Future<void>.delayed(_afterglow);

    int leaked(String token, int closedAt) => [
      for (final request in requests.skip(closedAt))
        if (UserLab.userOf(request, {token: 'closed'}) != null) request,
    ].length;
    final leakedFirst = leaked(firstToken, firstClosedAt);
    final leakedBob = leaked(bobToken, bobClosedAt);
    final pulls = [
      for (final request in requests.skip(bobClosedAt))
        if (request.method == 'GET') request,
    ];
    final current = third.credentials.token ?? '';
    final pullsOfCurrent = [
      for (final request in pulls)
        if (UserLab.userOf(request, {current: alice}) == alice) request,
    ];

    final evidence =
        'Three switches in ${watch.elapsedMilliseconds} ms. Sockets: '
        '${lab.sockets.opened} opened, ${lab.sockets.closed} closed, '
        '${lab.sockets.stillOpen} open — the session on screen\'s. After '
        'each session closed, requests with its token: alice\'s first '
        '$leakedFirst, bob\'s $leakedBob. Pulls since the last switch: '
        '${pulls.length}, ${pullsOfCurrent.length} of them alice\'s current '
        'session\'s.';
    return lab.sockets.opened == 3 &&
            lab.sockets.stillOpen == 1 &&
            leakedFirst == 0 &&
            leakedBob == 0 &&
            pulls.length == pullsOfCurrent.length
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A closed session kept a socket open or kept sending. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U10
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _forgetDuringASync(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final session = await lab.switchTo(alice);
    await session.sync.service.sync();
    final todo = await session.todos.create(title: 'Sent while forgotten');
    final token = session.credentials.token ?? '';
    await lab.simulate('delay', {
      'milliseconds': 1500,
      'requests': 1,
      'user': alice,
    });
    final run = session.sync.service.sendNow().then<Object?>(
      (stats) => stats,
      onError: (Object error) => error,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final watch = Stopwatch()..start();
    await lab.sessions.forget(alice);
    watch.stop();
    final ended = await run;
    final mark = lab.client.requests.length;
    await Future<void>.delayed(_afterglow);
    final after = [
      for (final request in lab.client.requests.skip(mark))
        if (UserLab.userOf(request, {token: alice}) != null) request,
    ];
    final onServer = (await lab.getAs(alice, '/todos/${todo.id}')).statusCode;
    final left = await _leftOf(lab, alice);

    final evidence =
        'The forget waited ${watch.elapsedMilliseconds} ms for her run, '
        'which ended: ${ended is SyncStats ? '${ended.pushed} pushed' : '$ended'}; '
        'the server answers her todo with $onServer. After it: '
        '${after.length} request(s) under her token; her database, opened '
        'again, holds ${left.todos} todo(s) and ${left.queued} queued.';
    return ended is SyncStats &&
            ended.pushed == 1 &&
            onServer == 200 &&
            after.isEmpty &&
            left.todos == 0 &&
            left.queued == 0
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The run was cut, or something was written or sent after the '
            'forget. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// U11
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _renewalIsPerDevice(
  ScenarioContext ctx,
  UserLabOpener openLab,
) async {
  final one = openLab(ctx);
  final two = openLab(ctx, device: _secondDevice);
  try {
    final alice = one.newUser('alice');
    two.knows(alice);
    final a = await one.switchTo(alice);
    final b = await two.switchTo(alice);
    await a.sync.service.sync();
    await b.sync.service.sync();
    final (tokenA, tokenB) = (a.credentials.token!, b.credentials.token!);

    await one.auth.logout(tokenA);
    final markA = one.client.responses.length;
    await a.sync.service.sync();
    final markB = two.client.responses.length;
    await b.sync.service.sync();
    final answersA = [
      for (final response in one.client.responses.skip(markA)) response.status,
    ];
    final answersB = [
      for (final response in two.client.responses.skip(markB)) response.status,
    ];

    final evidence =
        'The server forgot the first device\'s token: its sync answered '
        '${answersA.where((s) => s == 401).length} × 401 and renewed '
        '(${a.credentials.token != tokenA ? 'a new token' : 'the same token'}). '
        'The second device\'s sync: ${answersB.where((s) => s == 401).length} '
        '× 401 of ${answersB.length} requests, its token '
        '${b.credentials.token == tokenB ? 'unchanged' : 'changed'}.';
    return answersA.contains(401) &&
            a.credentials.token != tokenA &&
            answersB.isNotEmpty &&
            !answersB.contains(401) &&
            b.credentials.token == tokenB
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'One device\'s sign-in touched the other\'s. $evidence',
          );
  } finally {
    await two.close();
    await one.close();
  }
}

// ---------------------------------------------------------------------------
// U12
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _forgetIsPerDevice(
  ScenarioContext ctx,
  UserLabOpener openLab,
) async {
  final one = openLab(ctx);
  final two = openLab(ctx, device: _secondDevice);
  try {
    final alice = one.newUser('alice');
    two.knows(alice);
    final a = await one.switchTo(alice);
    await a.sync.service.sync();
    final written = [
      (await a.todos.create(title: 'Kept on the other device')).id,
      (await a.todos.create(title: 'Kept on the server')).id,
    ];
    await a.sync.service.sync();
    final b = await two.switchTo(alice);
    await b.sync.service.sync();

    await one.sessions.forget(alice);
    final left = await _leftOf(one, alice);
    final onTwo = [
      for (final todo in await b.todos.getAll())
        if (written.contains(todo.id)) todo.id,
    ];
    final onServer = [
      for (final id in written)
        if ((await one.getAs(alice, '/todos/$id')).statusCode == 200) id,
    ];
    final again = await one.switchTo(alice);
    final pulled = await again.sync.service.sync();
    final back = [
      for (final todo in await again.todos.getAll())
        if (written.contains(todo.id)) todo.id,
    ];

    final evidence =
        'Forgotten on ${one.device.id}: its database opened again holds '
        '${left.todos} todo(s). ${two.device.id} still lists ${onTwo.length} '
        'of the 2; the server answers 200 for ${onServer.length}. Signed in '
        'again on ${one.device.id}: one sync pulled ${pulled.pulled} row(s), '
        '${back.length} of her 2 todos back.';
    return left.todos == 0 &&
            onTwo.length == 2 &&
            onServer.length == 2 &&
            back.length == 2
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Forgetting on one device reached another, or the server. '
            '$evidence',
          );
  } finally {
    await two.close();
    await one.close();
  }
}
