import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show TransportException;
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
/// its own.
List<Scenario> userScenarios({
  UserLab Function(ScenarioContext ctx) openLab = UserLab.open,
}) => [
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
];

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
    final queuedOffline = (await session.db.takeOutbox()).length;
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
    final stillQueued = (await session.db.takeOutbox()).length;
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
    final left = (await session.db.takeOutbox())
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
