import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/scenarios/recording_client.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart'
    show wipeScenarioDatabase;
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/data/attachment_text.dart';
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
final List<Scenario> searchScenarios = [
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
];

/// Empties every row the search scenarios write.
///
/// The index itself is not touched here: `_start` clears it through the
/// engine and backfills from whatever these tables hold afterwards, so
/// emptying them is all this has to do.
///
/// The sync wipe is part of this because S3 and S5 push rows to the server
/// and pull them back like any other sync scenario.
Future<void> wipeSearchScenarioDatabase(AppDatabase db) async {
  await wipeScenarioDatabase(db);
  await db.transaction(() async {
    await db.delete(db.articleSections).go();
    await db.delete(db.articles).go();
    await db.delete(db.quotes).go();
    await db.delete(db.messages).go();
  });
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
}) {
  final owned = client ?? _signedIn(ctx);
  return SearchEngine<AppDatabase>(
    db: ctx.db,
    config: appSearchConfig.copyWith(
      indexDebounce: config,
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
