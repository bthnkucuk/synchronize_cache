import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart' show groupDigits;
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/scratch_reset.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:docs_example/features/lab/data/scenarios/user_scenarios.dart'
    show UserLabOpener, openUserLab;
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/search/cubit/search_cubit.dart'
    show AppSearchState;
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/data/attachment_text.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/model/paged_results.dart';
import 'package:docs_example/features/search/model/search_status.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/authorized_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:search_engine/search_engine.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// How many items S6 generates: the smallest of [labBulkSizes], so the
/// scenario finishes in a moment. The bigger sizes are for the lab, by hand.
const _bulkItems = 1000;

/// Behaviours the search engine must guarantee, checked against a real
/// index — and, where a document has to be downloaded, the real backend.
///
/// The first two are the findings that made the engine what it is: an index
/// driven by an `updated_at` cursor misses a row that arrives with an older
/// timestamp (K1-16), and an index that builds its documents in one loop
/// loses everything behind the first row it cannot read (K1-17).
final List<Scenario> searchScenarios = searchScenariosWith();

/// [searchScenarios], with SR-2's scenario device opened by [openLab] — the
/// platform's storage by default, a test's own directory in a test.
List<Scenario> searchScenariosWith({UserLabOpener openLab = openUserLab}) => [
  const Scenario(
    id: 'S1',
    title: 'A row pulled with an older timestamp is still searchable',
    expectation:
        'A note that arrives through a pull with an updated_at older than '
        'rows already indexed becomes searchable by itself, with nothing to '
        'tell the index about it.',
    run: _olderPulledRowIsIndexed,
  ),
  const Scenario(
    id: 'S2',
    title: 'One row the app cannot read does not stop the others',
    expectation:
        'When building the document of one note throws, every other note of '
        'the same batch is indexed, the failure is counted, and the bad row '
        'is the only one missing.',
    run: _poisonRowDoesNotBlockTheBatch,
  ),
  const Scenario(
    id: 'S3',
    title: 'The text behind a note arrives later, after two failed downloads',
    expectation:
        'A note is searchable by its title at once. Its attachment fails to '
        'download twice with 503 — which costs it no retry budget — and its '
        'text becomes searchable at the attempt that gets through.',
    run: _attachmentArrivesAfterRetries,
  ),
  const Scenario(
    id: 'S4',
    title: 'Editing a child row updates its parent in the index',
    expectation:
        'An article whose text lives in article_sections is re-indexed when '
        'one of those sections changes: the new word finds the article.',
    run: _childChangeUpdatesTheParent,
  ),
  const Scenario(
    id: 'S5',
    title: 'A delete made on another device removes the hit',
    expectation:
        'After another device deletes a synced todo, the pull that brings '
        'the tombstone also takes the todo out of the search results.',
    run: _remoteDeleteRemovesTheHit,
  ),
  const Scenario(
    id: 'S6',
    title: 'A thousand rows, and the hit count is exactly right',
    expectation:
        'Generating $_bulkItems items writes a known number of rows '
        'containing "$markerWord", and searching for it returns exactly that '
        'many — with the insert, index and query times as evidence.',
    run: _bulkIndexIsComplete,
  ),
  const Scenario(
    id: 'S7',
    title: 'Searching keeps answering while the index is rebuilt',
    expectation:
        'A rebuild of every kind builds the new documents beside the live '
        'ones, so a search that runs while it is going on still returns the '
        'same hits — never an empty result.',
    run: _searchAnswersDuringARebuild,
  ),
  const Scenario(
    id: 'S8',
    title: 'The channels come from the data, and a #tag narrows the search',
    expectation:
        'After messages are written in three channels, scopesOf lists exactly '
        'those three; a search narrowed to two of them returns only their '
        'messages; and "#duyurular sunucu" parses to the word "sunucu" in '
        '#duyurular, which finds the messages of that channel alone.',
    run: _channelsComeFromTheData,
  ),
  // QA round 2, Part 2 "Search engine" (SR-1 – SR-3), and the labs round's
  // (S9 – S12).
  const Scenario(
    id: 'SR-1',
    title: 'A kind that cannot be searched is named, and the others answer',
    expectation:
        'With the notes\' index of this run\'s user made to look damaged by '
        'the engine\'s own seam (simulateDamage — no index table touched, '
        'nobody else\'s concerned), a search still answers from the todos '
        'and names the notes in failedKinds (the search tab\'s status line '
        'says they were left out), the engine reports the damage once, and '
        'the next pass builds the notes again. Every other user\'s index in '
        'the scratch database is left as it was.',
    run: _failedKindIsNamed,
  ),
  Scenario(
    id: 'SR-2',
    title: 'A user switch in the middle of a 10,000-row index pass',
    expectation:
        'alice has 10,000 notes being indexed; at about 30 % bob signs in. '
        'His index holds none of her documents; back as alice, her pass '
        'goes on from where it was cut — not from zero — and all 10,000 '
        'are found.',
    run: (ctx) => _switchMidIndex(openLab(ctx)),
  ),
  const Scenario(
    id: 'SR-3',
    title: 'Queries shorter than a trigram',
    expectation:
        'With the app\'s setting (three letters at least) "r3" is not run '
        '— too short, no hit, and the status line says so. The package\'s '
        'fallback for shorter words (minQueryLength 2) answers it from the '
        'titles: "r3 alpha" and "r3 beta", and no other.',
    run: _shortQueries,
  ),
  const Scenario(
    id: 'S9',
    title: 'Turkish letters and accents fold both ways',
    expectation:
        '"ışık", "isik" and "ISIK" find the same two notes — one written '
        '"Işık", one "isik"; "istanbul" finds "İstanbul"; "creme brulee" '
        'and "brûlée" find "Crème brûlée".',
    run: _turkishFolding,
  ),
  const Scenario(
    id: 'S10',
    title: 'Rows written while the index is rebuilt are not lost',
    expectation:
        'While a rebuild of every kind runs, 200 more items are written: '
        'when it is over and the next pass has run, the marker word finds '
        'exactly the items that carry it — the first thousand and the new '
        'ones — and the index is up to date.',
    run: _writesDuringARebuild,
  ),
  const Scenario(
    id: 'S11',
    title: 'A hit that arrives after the query was typed',
    expectation:
        'A search watched for a word only an attachment holds answers '
        'nothing; once the pull brings the note\'s attachment and the pass '
        'downloads its text, the same watch answers again, with the note — '
        'nobody typed the query again.',
    run: _hitArrivesWhileWatching,
  ),
  const Scenario(
    id: 'S12',
    title: 'Paging through 10,000 hits',
    expectation:
        '10,000 messages mention one word. Twenty pages of 50 — what "Show '
        'more" asks for — each answer in under 50 ms, and none repeats an '
        'id of another.',
    run: _pagingThroughManyHits,
  ),
];

/// Empties the scratch database before every run of a search scenario:
/// every row — the notes and todos S3 and S5 push and pull like any sync
/// scenario, the outbox, the cursors, the lab's articles, quotes and
/// messages — and the search index itself, of every user a run ever made
/// up here ([resetScratchDatabase]).
///
/// The index used to be left to `_start`, which clears the shared documents
/// and the run's own user through the engine. Every *other* user's tables
/// stayed, and every run's engine opens them all again on `start()`: once
/// one of them was damaged (QA round 3's N1 — SR-1 emptied the notes'
/// postings of every user, not only its own), every scenario after it
/// crashed on another run's table, and so did every run of the list after
/// that. Dropped with the rest, nothing of a run reaches the next one.
Future<void> wipeSearchScenarioDatabase(AppDatabase db) async {
  await resetScratchDatabase(db);
}

// ---------------------------------------------------------------------------
// S1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _olderPulledRowIsIndexed(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _live);
  final seen = _EventLog(search);
  try {
    // Something recent, indexed first — this is what used to move the
    // cursor past everything older.
    await _putNote(ctx, title: 'Recent local note');
    await _start(ctx, search);
    await search.indexNow();

    // Nothing below calls the engine: the pass that indexes the row that
    // arrives next is the engine's own, and this is how the scenario waits
    // for it instead of sleeping.
    final pass = seen.nextCompleted();

    // What a pull writes: a row from another device, months older.
    final arrived = await _putNote(
      ctx,
      title: 'Ledger from last winter',
      updatedAt: DateTime.utc(2025, 2, 3),
    );

    final completed = await pass;
    final hits = await _hits(search, 'Ledger');
    final state = await search.watchIndexState().first;

    if (completed != null && hits.contains(arrived)) {
      return ScenarioOutcome.pass(
        'The pulled note (updated_at 2025-02-03, older than the note indexed '
        'before it) was indexed by a pass nobody asked for: '
        '${completed.stats}, ${_ms(completed.took)}. Searching "Ledger" '
        'returns it, and the index is $state.',
      );
    }
    return ScenarioOutcome.fail(
      'The pulled note never became searchable — the engine reported '
      '${completed == null ? 'no pass at all' : '${completed.stats}'} and '
      'the index is $state. An index driven by an updated_at cursor cannot '
      'see this row: its timestamp is behind the cursor the recent note '
      'left.',
    );
  } finally {
    await seen.cancel();
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S2
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _poisonRowDoesNotBlockTheBatch(
  ScenarioContext ctx,
) async {
  final ids = [
    for (var i = 0; i < 5; i++)
      await _putNote(ctx, title: 'Thicket report number $i'),
  ];
  final poisoned = ids[2];

  final search = _engine(
    ctx,
    config: _quiet,
    tables: (db) => [
      SearchableTable.of(
        db.notes,
        // A row the app cannot read: the callback that builds its title
        // throws, the way a broken payload or a failed decryption would.
        title: (Note note) => note.id == poisoned
            ? throw StateError('this note cannot be read')
            : note.title,
      ),
    ],
  );

  final seen = _EventLog(search);
  try {
    await _start(ctx, search);
    final stats = await search.indexNow();
    final found = await _hits(search, 'Thicket');
    final good = ids.where((id) => id != poisoned).toSet();
    final failures = seen.failures;

    final evidence =
        'indexed=${stats.indexed}, failed=${stats.failed}; '
        '${found.length} of the 5 notes are searchable; the engine reported '
        '${failures.length} DocumentFailedEvent '
        '${failures.map((f) => '(${f.kind}/${f.id} at ${f.stage.name})').join(', ')}.';

    if (found.toSet().containsAll(good) &&
        !found.contains(poisoned) &&
        failures.length == 1 &&
        failures.single.id == poisoned) {
      return ScenarioOutcome.pass(
        'The four readable notes were indexed and the unreadable one was '
        'reported on its own instead of taking the batch with it. $evidence',
      );
    }
    return ScenarioOutcome.fail(
      'One unreadable row cost the batch: the notes behind it are missing '
      'from the index. $evidence',
    );
  } finally {
    await seen.cancel();
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _attachmentArrivesAfterRetries(
  ScenarioContext ctx,
) async {
  // An attachment is as private as its note: the download carries the
  // scenario's token, like the sync does.
  final client = _signedIn(ctx);
  final sync = _syncEngine(ctx, client);
  // A word that occurs only in the attachment, never in the note itself.
  final marker = 'kestanelik${_uuid.v4().substring(0, 6)}';

  // The two failures are produced here rather than with the server's
  // `fail_attachments` switch. The switch is server-wide: the app running
  // in the tab next door retries an attachment of its own every few
  // seconds and would eat the armed failures, which made this scenario
  // report "inconclusive" on about every second run. The download below is
  // the real one, against the real endpoint; what the scenario decides is
  // only whether its answer counts this time — and `AttachmentUnavailable`
  // with 503 is exactly what the server's own outage produces.
  var attempts = 0;
  // Set as soon as the note exists; every other note in the scratch
  // database downloads as usual.
  String? failingNote;
  final search = _engine(
    ctx,
    config: _quiet,
    client: client,
    tables: (db) => [
      db.todos,
      SearchableTable.of(
        db.notes,
        content: (Note note) async {
          final text = await attachmentText(note, client: client);
          if (note.id != failingNote) return text;
          attempts++;
          if (attempts <= 2) throw AttachmentUnavailable(note.id, 503);
          return text;
        },
      ),
      db.quotes,
      db.messages,
    ],
  );

  try {
    final id = await _createNote(ctx, title: 'Marble hearing minutes');
    failingNote = id;
    await sync.sync();

    await _simulate(ctx, 'attach', {
      'id': id,
      'user': ctx.user,
      'text': 'The transcript mentions $marker twice.',
    });
    // The note learns the address of its document, never the document.
    await sync.sync(pushKinds: const {});
    final url = (await _note(ctx, id))?.attachmentUrl;
    if (url == null) {
      return const ScenarioOutcome.fail(
        'Inconclusive: the pull did not bring the attachment_url, so there '
        'was nothing to download.',
      );
    }

    await _start(ctx, search);
    final seen = _EventLog(search);

    // Two passes whose download does not count, then the third.
    final first = await search.indexNow();
    await search.indexNow();
    final titleHits = await _hits(search, 'Marble');
    final earlyContentHits = await _hits(search, marker);
    final waiting = await search.watchIndexState().first;

    if (!titleHits.contains(id)) {
      await seen.cancel();
      return ScenarioOutcome.fail(
        'The note was not searchable by its title while its attachment was '
        'failing: $first. The title is in the row and must not wait for a '
        'download.',
      );
    }
    if (earlyContentHits.isNotEmpty) {
      await seen.cancel();
      return ScenarioOutcome.fail(
        'The attachment text was indexed although the first $attempts '
        'downloads failed, so a document was written from an answer nobody '
        'got.',
      );
    }

    // Nothing fails any more; the next pass brings the text.
    var contentHits = <String>[];
    for (var attempt = 0; attempt < 3 && contentHits.isEmpty; attempt++) {
      await search.indexNow();
      contentHits = await _hits(search, marker);
    }
    final failures = seen.failures;
    await seen.cancel();

    final tries = await _tryCountOf(ctx, kind: 'notes', id: id);
    final environmental = failures
        .where((f) => f.stage == IndexStage.content && f.isEnvironmental)
        .length;

    final evidence =
        'the engine reported $environmental content failures it called '
        'environmental (of ${failures.length} in all), try_count is $tries, '
        'and while the download was failing the index said '
        'contentPending=${waiting.contentPending}, stuck=${waiting.stuck}.';

    if (contentHits.contains(id) && tries == 0 && environmental == 2) {
      return ScenarioOutcome.pass(
        'The title was searchable while two downloads failed with 503 and '
        'the text became searchable at the third attempt, without the note '
        'spending a single retry from its budget — a server that is down is '
        'not the row\'s fault. $evidence',
      );
    }
    return ScenarioOutcome.fail(
      'The attachment text is ${contentHits.contains(id) ? '' : 'not '}'
      'searchable after the retries, and $evidence',
    );
  } finally {
    search.dispose();
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// S4
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _childChangeUpdatesTheParent(
  ScenarioContext ctx,
) async {
  final search = _engine(ctx, config: _live);
  const articleId = 'scenario-article';
  final added = 'fenerbahce${_uuid.v4().substring(0, 6)}';

  try {
    await ctx.db
        .into(ctx.db.articles)
        .insert(
          ArticlesCompanion.insert(
            id: articleId,
            title: 'Granite and timber',
            summary: const Value('What the survey found'),
            updatedAt: DateTime.utc(2026, 3, 1),
          ),
          mode: InsertMode.insertOrReplace,
        );
    await _putSection(ctx, articleId, ordinal: 0, body: 'the first paragraph');
    await _start(ctx, search);
    await search.indexNow();

    if ((await _hits(search, added)).isNotEmpty) {
      return const ScenarioOutcome.fail(
        'Inconclusive: the word was already in the index before the section '
        'was written.',
      );
    }

    // Only the child row changes. The article itself is untouched.
    final seen = _EventLog(search);
    final pass = seen.nextCompleted();
    await _putSection(ctx, articleId, ordinal: 0, body: 'now mentions $added');

    final completed = await pass;
    final found = await _hits(search, added);
    await seen.cancel();

    if (found.contains(articleId)) {
      return ScenarioOutcome.pass(
        'Writing one article_sections row set off a pass of its own '
        '(${completed?.stats}) and re-indexed the article the section '
        'belongs to: searching for the new word returns the article, not the '
        'section. Nothing wrote to the articles table.',
      );
    }
    return ScenarioOutcome.fail(
      'The article was not re-indexed after its section changed '
      '(${completed == null ? 'no pass ran at all' : '${completed.stats}'}), '
      'so its document still holds the old text.',
    );
  } finally {
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _remoteDeleteRemovesTheHit(ScenarioContext ctx) async {
  final client = RecordingClient(inner: ctx.client);
  final sync = _syncEngine(ctx, client);
  final search = _engine(ctx, config: _live);
  final id = 'scenario-${_uuid.v4()}';

  try {
    final now = DateTime.now().toUtc();
    await SyncWriter<AppDatabase>(ctx.db)
        .forTable(todoSyncTable(ctx.db))
        .insertAndEnqueue(
          Todo(
            id: id,
            userId: ctx.user,
            title: 'Compass calibration',
            updatedAt: now,
          ),
          localTimestamp: now,
        );
    await sync.sync();
    await _start(ctx, search);
    await search.indexNow();

    if (!(await _hits(search, 'Compass')).contains(id)) {
      return const ScenarioOutcome.fail(
        'Inconclusive: the todo was not searchable before the delete.',
      );
    }

    // Another device deletes it; the server keeps a tombstone.
    final response = await client.delete(
      Uri.parse('${ctx.backendUrl}/todos/$id'),
      headers: ctx.authorization,
    );
    if (response.statusCode >= 300) {
      return ScenarioOutcome.fail(
        'Inconclusive: the server refused the delete '
        '(${response.statusCode} ${response.body}).',
      );
    }

    final seen = _EventLog(search);
    final pass = seen.nextCompleted();
    await sync.sync(pushKinds: const {});
    final completed = await pass;
    final found = await _hits(search, 'Compass');
    await seen.cancel();

    if (!found.contains(id)) {
      return ScenarioOutcome.pass(
        'The pull wrote the tombstone and the document went with it — the '
        'pass that followed reported ${completed?.stats}, and "Compass" no '
        'longer returns the todo, with nothing in the app asking the index '
        'to forget it.',
      );
    }
    return ScenarioOutcome.fail(
      'The deleted todo is still in the search results after '
      '${completed == null ? 'no pass at all' : '${completed.stats}'} — a '
      'hit that opens nothing is worse than no hit.',
    );
  } finally {
    search.dispose();
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// S6
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _bulkIndexIsComplete(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _quiet);
  final seen = _EventLog(search);
  try {
    final data = SearchLabData(ctx.db);
    final written = await data.generate(count: _bulkItems, seed: 1);

    await _start(ctx, search);
    final stats = await search.indexNow();

    final query = Stopwatch()..start();
    final hits = await _hits(search, markerWord, limit: _bulkItems);
    final queried = query.elapsed;
    final state = await search.watchIndexState().first;

    final evidence =
        '${written.rows} rows written in ${_ms(written.elapsed)}; '
        '${stats.indexed} documents indexed in ${_ms(seen.indexingTime)} '
        'over ${seen.batches} batches; the query took ${_ms(queried)}; '
        'the index is $state.';

    if (hits.length == written.markers && state.isUpToDate) {
      return ScenarioOutcome.pass(
        'Every one of the ${written.markers} items carrying "$markerWord" is '
        'in the index — no row was skipped and none was indexed twice. '
        '$evidence',
      );
    }
    return ScenarioOutcome.fail(
      'Searching "$markerWord" returned ${hits.length} hits, but exactly '
      '${written.markers} of the generated items contain it. $evidence',
    );
  } finally {
    await seen.cancel();
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S7
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _searchAnswersDuringARebuild(
  ScenarioContext ctx,
) async {
  final search = _engine(ctx, config: _quiet);
  try {
    await SearchLabData(ctx.db).generate(count: _bulkItems, seed: 2);
    await _start(ctx, search);
    await search.indexNow();

    final before = await _hits(search, markerWord, limit: _bulkItems);
    if (before.isEmpty) {
      return const ScenarioOutcome.fail(
        'Inconclusive: nothing was indexed before the rebuild.',
      );
    }

    // Searching while the rebuild runs, not after it: the answers must come
    // from the live index the whole time.
    final rebuilt = search.rebuild();
    final during = <int>[];
    while (during.length < 20) {
      during.add((await _hits(search, markerWord, limit: _bulkItems)).length);
      if (during.length > 2) {
        final state = await search.watchIndexState().first;
        if (state.isUpToDate && during.length > 5) break;
      }
    }
    final stats = await rebuilt;
    final after = await _hits(search, markerWord, limit: _bulkItems);

    final lowest = during.reduce((a, b) => a < b ? a : b);
    final evidence =
        '${before.length} hits before, ${during.length} searches during the '
        'rebuild returned between $lowest and '
        '${during.reduce((a, b) => a > b ? a : b)}, ${after.length} after; '
        'the rebuild wrote ${stats.indexed} documents.';

    if (lowest == before.length && after.length == before.length) {
      return ScenarioOutcome.pass(
        'Every search made while the index was being rebuilt returned the '
        'same hits as before it — the new documents are built beside the '
        'live ones and swapped in. $evidence',
      );
    }
    return ScenarioOutcome.fail(
      'A search made during the rebuild saw an index that was still being '
      'filled, which is a hole in the results nobody can explain. $evidence',
    );
  } finally {
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S8
// ---------------------------------------------------------------------------

/// The channels S8 writes its messages in: three of the lab's four, so a
/// list that came from anywhere but the data would give itself away.
const _s8Channels = ['duyurular', 'destek', 'random'];

/// Messages per channel in S8, every one of them about the same word.
const _s8PerChannel = 4;

Future<ScenarioOutcome> _channelsComeFromTheData(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _quiet);
  try {
    for (final channel in _s8Channels) {
      for (var i = 0; i < _s8PerChannel; i++) {
        await ctx.db
            .into(ctx.db.messages)
            .insert(
              MessagesCompanion.insert(
                id: 'scenario-$channel-$i',
                sender: 'Işıl Kaya',
                body: 'sunucu yanıt vermiyor, deneme $i',
                channel: channel,
                updatedAt: DateTime.utc(2026, 5, 1, 9, i),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
    }
    await _start(ctx, search);
    final stats = await search.indexNow();

    final channels = await search.scopesOf('messages');
    const two = {'duyurular', 'destek'};
    final narrowed = await _channelsOfHits(search, 'sunucu', two);
    // What a search field makes of a channel typed in front of the words.
    final typed = parseScopeTags('#duyurular sunucu', channels);
    final tagged = await _channelsOfHits(search, typed.text, typed.scopes);

    final evidence =
        '${stats.indexed} messages indexed; scopesOf(messages) is '
        '$channels; the search narrowed to #duyurular and #destek returned '
        '${narrowed.length} of ${_s8Channels.length * _s8PerChannel} '
        'messages, from ${narrowed.toSet()}; "#duyurular sunucu" parsed to '
        '"${typed.text}" in ${typed.scopes}, whose search returned '
        '${tagged.length}, from ${tagged.toSet()}.';

    if (channels.join(' ') == 'destek duyurular random' &&
        narrowed.length == two.length * _s8PerChannel &&
        narrowed.every(two.contains) &&
        typed == const ScopeTags(text: 'sunucu', scopes: {'duyurular'}) &&
        tagged.length == _s8PerChannel &&
        tagged.every((channel) => channel == 'duyurular')) {
      return ScenarioOutcome.pass(
        'The channels are the three the messages were written in, read from '
        'the index rather than from a list in the app; two of them narrow a '
        'search to their messages alone, and a typed #tag narrows it the '
        'way a picked chip does. $evidence',
      );
    }
    return ScenarioOutcome.fail(
      'The channels, or what they narrow a search to, are not what the '
      'messages say. $evidence',
    );
  } finally {
    search.dispose();
  }
}

/// The channel of every message [text] finds in [scopes], hit by hit.
Future<List<String?>> _channelsOfHits(
  SearchEngine<AppDatabase> search,
  String text,
  Set<String> scopes,
) async {
  final found = await search.search(
    SearchQuery(
      text: text,
      kinds: const {'messages'},
      scopes: scopes,
      limit: 50,
    ),
  );
  return [for (final hit in found.hits) hit.scope];
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Only the scenario's own `indexNow()` ever indexes anything: the debounce
/// is longer than any run, so a background pass cannot consume one of the
/// failures a scenario is counting.
const _quiet = Duration(seconds: 30);

/// The engine as the app configures it, but with a debounce short enough for
/// a scenario to wait for — the scenarios that prove indexing happens on its
/// own use this and never call `indexNow()`.
const _live = Duration(milliseconds: 100);

/// Attaches [search] to an index that holds nothing from the scenario before
/// it, and queues everything the wipe left behind.
///
/// `clear` is what makes a scenario independent. The rows a scenario writes
/// by hand have no `user_id` and are indexed as shared, under `''`; the
/// ones a pull brings carry the scenario's user, and are indexed under it.
/// Clearing both takes the documents, the queue and what the engine
/// remembers with them. The `start()` that follows finds no state and
/// backfills, so the pass each scenario then drives is the only one that
/// ever wrote anything.
Future<void> _start(
  ScenarioContext ctx,
  SearchEngine<AppDatabase> search,
) async {
  await search.clear(userId: '');
  await search.clear(userId: ctx.user);
  await search.start(userId: ctx.user);
}

SearchEngine<AppDatabase> _engine(
  ScenarioContext ctx, {
  required Duration config,
  List<SearchSource> Function(AppDatabase db)? tables,
  http.Client? client,
  int? minQueryLength,
}) {
  final owned = client ?? _signedIn(ctx);
  return SearchEngine<AppDatabase>(
    db: ctx.db,
    config: appSearchConfig.copyWith(
      indexDebounce: config,
      minQueryLength: minQueryLength,
      // A failed document is due again at the next pass instead of in
      // minutes: a scenario that waits for a backoff is a scenario nobody
      // runs twice.
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 1),
    ),
    tables:
        tables?.call(ctx.db) ??
        [
          ctx.db.todos,
          SearchableTable.of(
            ctx.db.notes,
            content: (Note note) => attachmentText(note, client: owned),
          ),
          SearchableTable.of(
            ctx.db.articles,
            content: (Article article) => articleText(ctx.db, article),
            dependsOn: [
              SearchDependency(
                ctx.db.articleSections,
                parentId: ctx.db.articleSections.articleId,
              ),
            ],
          ),
          ctx.db.quotes,
          ctx.db.messages,
        ],
  );
}

/// An [http.Client] that sends the scenario's token with every request —
/// what the attachment downloads need.
http.Client _signedIn(ScenarioContext ctx) => AuthorizedClient(
  UserCredentials(
    userId: ctx.user,
    auth: AuthClient(backendUrl: Uri.parse(ctx.backendUrl), client: ctx.client),
    token: ctx.token,
  ),
  backendUrl: Uri.parse(ctx.backendUrl),
  inner: ctx.client,
);

SyncEngine<AppDatabase> _syncEngine(ScenarioContext ctx, http.Client client) =>
    SyncEngine<AppDatabase>(
      db: ctx.db,
      transport: RestTransport(
        base: Uri.parse(ctx.backendUrl),
        token: ctx.bearer,
        client: client,
        maxRetries: 0,
        backoffMin: const Duration(milliseconds: 1),
        requestTimeout: const Duration(seconds: 30),
      ),
      tables: [todoSyncTable(ctx.db), noteSyncTable(ctx.db)],
      config: const SyncConfig(),
    );

/// The ids the index returns for [query].
Future<List<String>> _hits(
  SearchEngine<AppDatabase> search,
  String query, {
  Set<String>? kinds,
  int limit = 50,
}) async {
  final found = await search.search(
    SearchQuery(text: query, kinds: kinds, limit: limit),
  );
  return [for (final hit in found.hits) hit.id];
}

/// Everything the engine said while a scenario ran.
///
/// This is how the scenarios wait: for an indexing pass to finish, instead of
/// for a duration somebody guessed. It is also the evidence — "the engine
/// reported two content failures and called both environmental" says more
/// than "the word was findable in the end".
final class _EventLog {
  new(SearchEngine<AppDatabase> search) {
    _subscription = search.events.listen(_record);
  }

  final List<SearchEvent> _events = [];
  late final StreamSubscription<SearchEvent> _subscription;
  Completer<IndexingCompleted?>? _waiting;

  void _record(SearchEvent event) {
    _events.add(event);
    final waiting = _waiting;
    if (event is IndexingCompleted && waiting != null && !waiting.isCompleted) {
      waiting.complete(event);
    }
  }

  /// The documents the engine could not index.
  List<DocumentFailedEvent> get failures =>
      _events.whereType<DocumentFailedEvent>().toList();

  /// The kinds a search found damaged, as the engine reported them.
  List<String?> get damagedKinds => [
    for (final event in _events.whereType<IndexingErrorEvent>()) event.kind,
  ];

  /// The kinds of every rebuild the engine started.
  List<Set<String>> get rebuiltKinds => [
    for (final event in _events.whereType<RebuildStarted>()) event.kinds,
  ];

  /// Batches reported so far.
  int get batches => _events.whereType<IndexingProgress>().length;

  /// How long every pass together took, as the engine measured it.
  Duration get indexingTime => _events.whereType<IndexingCompleted>().fold(
    Duration.zero,
    (total, event) => total + event.took,
  );

  /// Completes with the next pass the engine finishes, or with null when
  /// none happens within [timeout] — which is a failure of the scenario, not
  /// a reason to keep waiting.
  ///
  /// Call it *before* the write that should set the pass off: the stream is
  /// a broadcast one, and an event that arrives before anybody listens is
  /// gone.
  Future<IndexingCompleted?> nextCompleted({
    Duration timeout = const Duration(seconds: 10),
  }) {
    final done = _waiting = Completer<IndexingCompleted?>();
    return done.future.timeout(timeout, onTimeout: () => null);
  }

  Future<void> cancel() => _subscription.cancel();
}

/// Writes a note the way a pull writes one: straight into the table, with no
/// outbox and no repository.
Future<String> _putNote(
  ScenarioContext ctx, {
  required String title,
  DateTime? updatedAt,
}) async {
  final id = 'scenario-${_uuid.v4()}';
  await ctx.db
      .into(ctx.db.notes)
      .insert(
        Note(
          id: id,
          // A pulled row carries its owner, and the index files it under
          // them — a row without one would only be indexed as shared.
          userId: ctx.user,
          title: title,
          updatedAt: updatedAt ?? DateTime.now().toUtc(),
        ).toInsertable(),
        mode: InsertMode.insertOrReplace,
      );
  return id;
}

/// Writes a note the way the app writes one — the row and the operation that
/// will push it — so a sync can deliver it to the server.
Future<String> _createNote(ScenarioContext ctx, {required String title}) async {
  final now = DateTime.now().toUtc();
  final note = Note(
    id: 'scenario-${_uuid.v4()}',
    userId: ctx.user,
    title: title,
    updatedAt: now,
  );
  await SyncWriter<AppDatabase>(ctx.db)
      .forTable(noteSyncTable(ctx.db))
      .insertAndEnqueue(note, localTimestamp: now);
  return note.id;
}

Future<Note?> _note(ScenarioContext ctx, String id) => (ctx.db.select(
  ctx.db.notes,
)..where((n) => n.id.equals(id))).getSingleOrNull();

Future<void> _putSection(
  ScenarioContext ctx,
  String articleId, {
  required int ordinal,
  required String body,
}) => ctx.db
    .into(ctx.db.articleSections)
    .insert(
      ArticleSectionsCompanion.insert(
        id: '$articleId-s$ordinal',
        articleId: articleId,
        heading: 'Section $ordinal',
        body: body,
        ordinal: ordinal,
      ),
      mode: InsertMode.insertOrReplace,
    );

/// How many attempts a document has spent — the retry budget lives on its
/// queue row, and `search_queue` is the one place to read it from.
///
/// The row class is inferred rather than named: `SearchQueueRow` is not part
/// of the package's public barrel.
Future<int> _tryCountOf(
  ScenarioContext ctx, {
  required String kind,
  required String id,
}) async {
  final row =
      await (ctx.db.select(ctx.db.searchQueue)
            ..where((row) => row.kind.equals(kind) & row.entityId.equals(id)))
          .getSingleOrNull();
  return row?.tryCount ?? 0;
}

/// Arms one of the backend's `POST /simulate/<what>` switches, with the
/// scenario's token: what it arms or does is that user's.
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

String _ms(Duration duration) =>
    '${(duration.inMicroseconds / 1000).round()} ms';

// ---------------------------------------------------------------------------
// SR-1
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _failedKindIsNamed(ScenarioContext ctx) async {
  // The engine's own seam for damage (`simulateDamage`, package round C):
  // the notes' index of this run's user behaves as a table SQLite found
  // damaged — left out and named, reported, built again by the next pass —
  // and no table is touched, nobody else's concerned. SR-1 used to empty
  // FTS5's shadow tables with SQL: `LIKE 'global_search__notes__%_data'`,
  // every scenario user's notes index in the scratch database, repaired for
  // its own user only, and every scenario after it crashed on another run's
  // table (QA round 3, N1).
  final search = _engine(ctx, config: _quiet);
  final seen = _EventLog(search);
  try {
    final bystanders = await _indexTablesOfOthers(ctx);
    final todo = await _putTodo(ctx, title: 'Buy a lantern');
    final note = await _putNote(ctx, title: 'Lantern repair notes');
    await _start(ctx, search);
    await search.indexNow();
    const query = SearchQuery(text: 'lantern');
    final before = await search.search(query);
    final tables = await _indexTables(ctx);
    // What the engine said so far — the first pass built every kind — is
    // not what the damage causes.
    await Future<void>.delayed(Duration.zero);
    final earlier = (
      damaged: seen.damagedKinds.length,
      rebuilt: seen.rebuiltKinds.length,
    );

    search.simulateDamage('notes');
    final during = await search.search(query);
    final line = searchStatusLine(
      AppSearchState(
        query: const AppSearchQuery(text: 'lantern'),
        results: PagedResults(first: during),
      ),
    );
    final whileDamaged = await _indexTables(ctx);
    final repair = await search.indexNow();
    final after = await search.search(query);
    final untouched = await _indexTablesOfOthers(ctx);
    // The engine's events reach their listeners a turn later.
    await Future<void>.delayed(Duration.zero);
    final reported = seen.damagedKinds.skip(earlier.damaged).toList();
    final rebuilt = {
      for (final kinds in seen.rebuiltKinds.skip(earlier.rebuilt)) ...kinds,
    };
    final error = during.failedKinds['notes'];
    final sameTables =
        tables.length == whileDamaged.length &&
        tables.containsAll(whileDamaged);

    final evidence =
        'Before: ${before.total} hits (${before.totalsByKind}). The notes '
        'made to look damaged (simulateDamage): failedKinds '
        '${during.failedKinds.keys.toList()} '
        '(${_failureInWords(error)}), ${during.total} hit(s) from '
        '${during.totalsByKind.keys.toList()}; the search tab says “$line”; '
        'reported once: ${reported.toList()}; '
        '${sameTables ? 'no index table touched (${tables.length} before, '
                  '${whileDamaged.length} while damaged)' : 'the index tables changed: $tables → $whileDamaged'}. '
        'The next pass (${repair.indexed} indexed) built again: '
        '${rebuilt.toList()}: failedKinds ${after.failedKinds.keys.toList()}, '
        '${after.total} hits. Index tables of other users: '
        '${bystanders.length} before, ${untouched.length} after, '
        '${bystanders.difference(untouched).isEmpty ? 'none of them touched' : 'changed'}.';
    return before.total == 2 &&
            error is SimulatedIndexDamage &&
            during.failedKinds.keys.toList().join() == 'notes' &&
            during.hits.map((hit) => hit.id).toList().join() == todo &&
            line.contains('Notes left out') &&
            reported.length == 1 &&
            reported.single == 'notes' &&
            sameTables &&
            rebuilt.contains('notes') &&
            after.failedKinds.isEmpty &&
            after.hits.map((hit) => hit.id).toSet().containsAll({todo, note}) &&
            bystanders.length == untouched.length &&
            bystanders.difference(untouched).isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A damaged kind took the others with it, went unnamed or '
            "unreported, was not built again, or a table — another user's — "
            'changed. $evidence',
          );
  } finally {
    await seen.cancel();
    search.dispose();
  }
}

/// Every document table of the search index in the scratch database: the
/// engine's FTS5 tables (their shadow tables go with them).
Future<Set<String>> _indexTables(ScenarioContext ctx) async {
  final rows = await ctx.db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        r"AND name LIKE 'global\_search\_\_%' ESCAPE '\' "
        "AND sql LIKE 'CREATE VIRTUAL TABLE%'",
      )
      .get();
  return {for (final row in rows) row.read<String>('name')};
}

/// The document tables of the search index that belong to neither the
/// run's user nor everybody (`__shared__`) — another user's, which a
/// scenario must leave alone: the engine names a user's tables with the
/// bytes of the id in hex (`__u<hex>__`).
Future<Set<String>> _indexTablesOfOthers(ScenarioContext ctx) async {
  final own = [
    for (final byte in utf8.encode(ctx.user))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  return {
    for (final name in await _indexTables(ctx))
      if (name.contains('__u') && !name.contains('__u${own}__')) name,
  };
}

// ---------------------------------------------------------------------------
// SR-2
// ---------------------------------------------------------------------------

/// How many notes SR-2 has indexed.
const _sr2Rows = 10000;

Future<ScenarioOutcome> _switchMidIndex(UserLab lab) async {
  try {
    final alice = lab.newUser('alice');
    final bob = lab.newUser('bob');
    var session = await lab.switchTo(alice);
    final marker = 'zanbak${_uuid.v4().substring(0, 6)}';

    // What a big pull writes: her rows, straight into the table — the
    // engine's triggers queue them, and a pass starts by itself.
    final at = DateTime.now().toUtc();
    final progress = Completer<IndexingProgress>();
    final listening = session.search.events.listen((event) {
      if (event is IndexingProgress &&
          event.total >= _sr2Rows &&
          event.progress >= 0.3 &&
          !progress.isCompleted) {
        progress.complete(event);
      }
    });
    await session.db.batch(
      (batch) => batch.insertAll(session.db.notes, [
        for (var i = 0; i < _sr2Rows; i++)
          Note(
            id: 'sr2-$i',
            userId: alice,
            title: 'Note $i about $marker',
            updatedAt: at,
          ).toInsertable(),
      ]),
    );
    final cut = await progress.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () => const IndexingProgress(0, 0),
    );
    await listening.cancel();

    session = await lab.switchTo(bob);
    final bobs = await session.search.search(SearchQuery(text: marker));

    session = await lab.switchTo(alice);
    final resumed = await session.search.indexNow();
    final hers = await session.search.search(SearchQuery(text: marker));
    final state = await session.search.watchIndexState().first;

    final evidence =
        'alice wrote ${groupDigits(_sr2Rows)} notes with “$marker”; the pass '
        'was at ${groupDigits(cut.done)} of ${groupDigits(cut.total)} '
        '(${(cut.progress * 100).round()} %) when bob signed in. bob\'s '
        'search for it: ${bobs.total} hit(s). Back as alice the pass went '
        'on: ${groupDigits(resumed.indexed)} indexed — not the '
        '${groupDigits(_sr2Rows)} again — and the word finds '
        '${groupDigits(hers.total)}; the index is $state.';
    return cut.total >= _sr2Rows &&
            cut.done < _sr2Rows &&
            bobs.total == 0 &&
            resumed.indexed < _sr2Rows &&
            hers.total == _sr2Rows &&
            state.isUpToDate
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The switch mixed the users\' indexes, or her pass started over '
            'or stayed half built. $evidence',
          );
  } finally {
    await lab.close();
  }
}

// ---------------------------------------------------------------------------
// SR-3
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _shortQueries(ScenarioContext ctx) async {
  final app = _engine(ctx, config: _quiet);
  // The same tables as the app's engine, and started only once that one is
  // gone: one engine per database. An engine registered with fewer kinds
  // drops the tables of the others when it starts — every user's
  // (`reconcile`), which on a scratch database with a damaged table of an
  // earlier run was QA round 3's "SQL logic error" of SR-3.
  final fallback = _engine(ctx, config: _quiet, minQueryLength: 2);
  try {
    final alpha = await _putTodo(ctx, title: 'r3 alpha');
    final beta = await _putTodo(ctx, title: 'r3 beta');
    final gamma = await _putTodo(ctx, title: 'r4 gamma');
    final titles = {alpha: 'r3 alpha', beta: 'r3 beta', gamma: 'r4 gamma'};
    await _start(ctx, app);
    await app.indexNow();

    const query = SearchQuery(text: 'r3');
    final short = await app.search(query);
    final line = searchStatusLine(
      AppSearchState(
        query: const AppSearchQuery(text: 'r3'),
        results: PagedResults(first: short),
      ),
    );
    await app.stop();
    await fallback.start(userId: ctx.user);
    final answered = await fallback.search(query);
    final found = {for (final hit in answered.hits) hit.id};

    final evidence =
        'The app\'s setting (minQueryLength ${appSearchConfig.minQueryLength}): '
        '"r3" too short: ${short.tooShort}, ${short.total} hit(s); the status '
        'line says “$line”. With minQueryLength 2 the fallback answered: '
        '${answered.total} hit(s) (usedFallback ${answered.usedFallback}) — '
        '${[for (final hit in answered.hits) '“${titles[hit.id]}”'].join(', ')}.';
    return short.tooShort &&
            short.total == 0 &&
            line == 'Type at least 3 characters' &&
            answered.usedFallback &&
            found.length == 2 &&
            found.containsAll({alpha, beta})
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A short query was run where it must not be, or the fallback '
            'answered another question. $evidence',
          );
  } finally {
    fallback.dispose();
    app.dispose();
  }
}

// ---------------------------------------------------------------------------
// S9
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _turkishFolding(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _quiet);
  try {
    final light = await _putNote(ctx, title: 'Işık ve ılık süt');
    final ascii = await _putNote(ctx, title: 'isik lambasi tamiri');
    final city = await _putNote(ctx, title: 'İstanbul\'da yağmur');
    final dessert = await _putNote(ctx, title: 'Crème brûlée tarifi');
    await _start(ctx, search);
    await search.indexNow();

    final expected = <String, Set<String>>{
      'ışık': {light, ascii},
      'isik': {light, ascii},
      'ISIK': {light, ascii},
      'istanbul': {city},
      'İSTANBUL': {city},
      'creme brulee': {dessert},
      'brûlée': {dessert},
    };
    final seen = <String, Set<String>>{
      for (final query in expected.keys)
        query: (await _hits(search, query)).toSet(),
    };
    String name(String id) => {
      light: 'Işık',
      ascii: 'isik',
      city: 'İstanbul',
      dessert: 'brûlée',
    }[id]!;
    final wrong = [
      for (final MapEntry(key: query, value: ids) in expected.entries)
        if (!_setEquals(ids, seen[query]!)) query,
    ];

    final evidence = [
      for (final MapEntry(key: query, value: ids) in seen.entries)
        '"$query" → ${ids.isEmpty ? 'nothing' : ids.map(name).join(' + ')}',
    ].join('; ');
    return wrong.isEmpty
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Not folded as the app promises: ${wrong.join(', ')}. $evidence',
          );
  } finally {
    search.dispose();
  }
}

bool _setEquals(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

// ---------------------------------------------------------------------------
// S10
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _writesDuringARebuild(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _quiet);
  try {
    final data = SearchLabData(ctx.db);
    final first = await data.generate(count: _bulkItems, seed: 3);
    await _start(ctx, search);
    await search.indexNow();

    final rebuild = search.rebuild();
    var written = 0;
    var markers = 0;
    for (var batch = 0; batch < 4; batch++) {
      final more = await data.generate(count: 50, seed: 10 + batch);
      written += more.items;
      markers += more.markers;
    }
    final rebuilt = await rebuild;
    final after = await search.indexNow();
    final hits = (await search.search(
      const SearchQuery(text: markerWord, limit: 1),
    )).total;
    final state = await search.watchIndexState().first;

    final evidence =
        '${first.items} items indexed, ${first.markers} carrying '
        '“$markerWord”; while the rebuild ran, $written more were written '
        'in 4 batches ($markers carrying it). The rebuild wrote '
        '${rebuilt.indexed} documents, the pass after it '
        '${after.indexed}: the index holds ${state.documents} documents for '
        '${first.items + written} items, ${state.queued} queued; '
        '“$markerWord” finds $hits of ${first.markers + markers}.';
    return state.documents == first.items + written &&
            state.isUpToDate &&
            hits == first.markers + markers
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A row written during the rebuild is missing, or counted twice. '
            '$evidence',
          );
  } finally {
    search.dispose();
  }
}

// ---------------------------------------------------------------------------
// S11
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _hitArrivesWhileWatching(ScenarioContext ctx) async {
  final client = _signedIn(ctx);
  final sync = _syncEngine(ctx, client);
  final search = _engine(ctx, config: _live, client: client);
  StreamSubscription<SearchResults>? watching;
  try {
    final marker = 'kiraz${_uuid.v4().substring(0, 6)}';
    final id = await _createNote(ctx, title: 'Harbour inspection minutes');
    await sync.sync();
    await _start(ctx, search);
    await search.indexNow();

    // The query is typed: a watch of it answers, and again whenever the
    // index changes.
    final answers = <int>[];
    final arrived = Completer<Duration>();
    final clock = Stopwatch();
    watching = search.watch(SearchQuery(text: marker)).listen((results) {
      answers.add(results.total);
      if (results.hits.any((hit) => hit.id == id) && !arrived.isCompleted) {
        arrived.complete(clock.elapsed);
      }
    });
    for (var i = 0; i < 50 && answers.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    await _simulate(ctx, 'attach', {
      'id': id,
      'user': ctx.user,
      'text': 'The minutes mention $marker at the east pier.',
    });
    clock.start();
    // The note learns the address of its attachment; nothing tells the
    // index, nor the watch.
    await sync.sync(pushKinds: const {});
    final after = await arrived.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => Duration.zero,
    );

    final evidence =
        'The watch of “$marker” answered $answers so far. The pull brought '
        'the note\'s attachment address; ${after == Duration.zero ? 'no answer with the note came within 10 s' : '${after.inMilliseconds} ms after it the same watch answered with the note'} '
        '— the query was not typed again.';
    return answers.isNotEmpty &&
            answers.first == 0 &&
            after > Duration.zero &&
            answers.last == 1
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The hit only comes when the query is typed again. $evidence',
          );
  } finally {
    await watching?.cancel();
    search.dispose();
    sync.dispose();
    client.close();
  }
}

// ---------------------------------------------------------------------------
// S12
// ---------------------------------------------------------------------------

/// How many messages S12 pages through.
const _s12Rows = 10000;

/// What a page may take at most.
const _s12Budget = Duration(milliseconds: 50);

Future<ScenarioOutcome> _pagingThroughManyHits(ScenarioContext ctx) async {
  final search = _engine(ctx, config: _quiet);
  try {
    final at = DateTime.utc(2026, 9, 29, 9);
    await ctx.db.batch(
      (batch) => batch.insertAll(ctx.db.messages, [
        for (var i = 0; i < _s12Rows; i++)
          MessagesCompanion.insert(
            id: 'scenario-s12-$i',
            sender: 'Ops',
            body: 'sunucu yanıt vermiyor, deneme $i',
            channel: 'destek',
            updatedAt: at.add(Duration(seconds: i)),
          ),
      ]),
    );
    await _start(ctx, search);
    await search.indexNow();

    const size = 50;
    const pages = 20;
    final times = <Duration>[];
    final ids = <String>{};
    var repeated = 0;
    var total = 0;
    for (var page = 0; page < pages; page++) {
      final watch = Stopwatch()..start();
      final results = await search.search(
        SearchQuery(
          text: 'sunucu',
          kinds: const {'messages'},
          limit: size,
          offset: page * size,
        ),
      );
      watch.stop();
      times.add(watch.elapsed);
      total = results.total;
      for (final hit in results.hits) {
        if (!ids.add(hit.id)) repeated++;
      }
    }
    final sorted = [...times]..sort();
    final slowest = sorted.last;
    final median = sorted[sorted.length ~/ 2];

    final evidence =
        '${groupDigits(_s12Rows)} messages mention “sunucu”: total '
        '${groupDigits(total)}. $pages pages of $size: ${groupDigits(ids.length)} '
        'ids, $repeated repeated; per page the slowest took ${_ms(slowest)}, '
        'the median ${_ms(median)} (the budget: ${_ms(_s12Budget)}).';
    return total == _s12Rows &&
            ids.length == pages * size &&
            repeated == 0 &&
            slowest < _s12Budget
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'A page was slow, or repeated what another had shown. $evidence',
          );
  } finally {
    search.dispose();
  }
}

/// Writes a todo the way a pull writes one: straight into the table, the
/// scenario's user's.
Future<String> _putTodo(ScenarioContext ctx, {required String title}) async {
  final id = 'scenario-${_uuid.v4()}';
  await ctx.db
      .into(ctx.db.todos)
      .insert(
        Todo(
          id: id,
          userId: ctx.user,
          title: title,
          updatedAt: DateTime.now().toUtc(),
        ).toInsertable(),
        mode: InsertMode.insertOrReplace,
      );
  return id;
}

/// A kind's failure in words: its type's name is minified in the release
/// build — SR-1's evidence read "(minified:a3o)" (QA round 4, N28).
String _failureInWords(Object? error) => switch (error) {
  null => 'nothing',
  SimulatedIndexDamage() => 'simulated damage',
  _ => 'another failure',
};
