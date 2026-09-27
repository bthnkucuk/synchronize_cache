import 'dart:async';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:search_engine/search_engine.dart';

import '../../helpers/search_harness.dart';
import '../../helpers/test_database.dart';

/// What the app's registration promises: both synced kinds and all three lab
/// kinds are indexed, a write of any sort reaches the index on its own, and
/// the text that has to be downloaded arrives without holding the rest back.
void main() {
  late AppDatabase db;
  late AppSearch search;
  late TodoRepository todos;
  late NoteRepository notes;

  setUp(() async {
    db = createTestDatabase();
    search = createTestSearch(db);
    todos = TodoRepository(db, todoSyncTable(db), userId: testUser);
    notes = NoteRepository(db, noteSyncTable(db), userId: testUser);
    await search.start(userId: testUser);
  });

  tearDown(() async {
    search.dispose();
    await db.close();
  });

  group('the synced kinds', () {
    test('a todo is searchable by its title and by its description', () async {
      await todos.create(title: 'Buy milk', description: 'from the corner');
      await search.indexNow();

      expect(await hitIds(search, 'milk'), hasLength(1));
      expect(await hitIds(search, 'corner'), hasLength(1));
    });

    test('a note is searchable by its title and by its body', () async {
      await notes.create(title: 'Groceries', body: 'bread and butter');
      await search.indexNow();

      final hits = await search.search(const SearchQuery(text: 'butter'));
      expect(hits.hits.single.kind, 'notes');
    });

    test('one query reaches both kinds, and the chip narrows it', () async {
      await todos.create(title: 'Reservation for dinner');
      await notes.create(title: 'Reservation code');
      await search.indexNow();

      final all = await search.search(const SearchQuery(text: 'reservation'));
      expect(all.totalsByKind, {'todos': 1, 'notes': 1});
      expect(all.groups.map((group) => group.kind), ['todos', 'notes']);

      expect(
        await hitIds(search, 'reservation', kinds: {'notes'}),
        hasLength(1),
      );
    });

    test('the matched part of a hit is marked, and only it', () async {
      await todos.create(title: 'Harbour inspection');
      await search.indexNow();

      final hit = (await search.search(const SearchQuery(text: 'harbour')))
          .hits
          .single;

      expect(hit.plainTitle, 'Harbour inspection');
      expect(
        [for (final segment in hit.title) (segment.text, segment.isMatch)],
        [('Harbour', true), (' inspection', false)],
      );
    });

    test('a deleted note stops being a hit', () async {
      final note = await notes.create(title: 'Temporary note');
      await search.indexNow();
      expect(await hitIds(search, 'Temporary'), hasLength(1));

      await notes.delete(note);
      await search.indexNow();

      expect(await hitIds(search, 'Temporary'), isEmpty);
    });
  });

  group('folding', () {
    // Accents are the index's own business (`remove_diacritics`);
    // `SearchFolding.turkish` adds dotless `ı`, which Unicode does not call a
    // variant of anything, and `queryVariants` adds the long tail through
    // the `diacritic` package.
    test('a query without diacritics finds the row that has them', () async {
      await notes.create(title: 'Işık Raporu', body: 'çalışma');
      await search.indexNow();

      for (final query in ['ışık', 'isik', 'IŞIK', 'Isik']) {
        expect(
          await hitIds(search, query),
          hasLength(1),
          reason: '"$query" should find "Işık Raporu"',
        );
      }
      expect(await hitIds(search, 'calisma'), hasLength(1));
    });

    test('igdir finds Iğdır, sehir finds şehir', () async {
      await notes.create(title: 'Iğdır gezisi', body: 'şehir merkezi');
      await search.indexNow();

      for (final query in ['igdir', 'Iğdır', 'sehir', 'şehir']) {
        expect(
          await hitIds(search, query),
          hasLength(1),
          reason: '"$query" should find the note',
        );
      }
    });

    test('a hit keeps the glyphs the row was written with', () async {
      await notes.create(title: 'Iğdır gezisi', body: 'şehir merkezi');
      await search.indexNow();

      final hit = (await search.search(const SearchQuery(text: 'igdir')))
          .hits
          .single;

      // Matched without the diacritics, shown with them: the index folds the
      // query, never the stored text.
      expect(hit.plainTitle, 'Iğdır gezisi');
      expect(hit.title.where((segment) => segment.isMatch), isNotEmpty);
      expect(
        [
          for (final segment in hit.title)
            if (segment.isMatch) segment.text,
        ],
        ['Iğdır'],
      );
    });
  });

  group('nothing in the app tells the index anything', () {
    test('a row written the way a pull writes it is indexed anyway', () async {
      // No outbox, no repository, and an `updated_at` older than everything
      // already indexed — the case an index driven by a cursor misses.
      await todos.create(title: 'Something recent');
      await search.indexNow();

      final pass = nextPass(search);
      await db
          .into(db.notes)
          .insert(
            Note(
              id: 'from-another-device',
              title: 'Arrived by pull',
              body: 'nobody typed this here',
              updatedAt: DateTime.utc(2025, 2, 3),
            ).toInsertable(),
            mode: InsertMode.insertOrReplace,
          );
      await pass;

      expect(await hitIds(search, 'Arrived'), ['from-another-device']);
    });

    test('a changed article section re-indexes its article', () async {
      await db
          .into(db.articles)
          .insert(
            ArticlesCompanion.insert(
              id: 'a1',
              title: 'Granite and timber',
              updatedAt: DateTime.utc(2026, 3),
            ),
          );
      await search.indexNow();
      expect(await hitIds(search, 'trombone'), isEmpty);

      final pass = nextPass(search);
      await db
          .into(db.articleSections)
          .insert(
            ArticleSectionsCompanion.insert(
              id: 'a1-s0',
              articleId: 'a1',
              heading: 'One',
              body: 'now mentions a trombone',
              ordinal: 0,
            ),
          );
      await pass;

      // The hit is the article, not the section: sections are not a kind.
      expect(await hitIds(search, 'trombone'), ['a1']);
    });
  });

  group('the text behind a note', () {
    test('an attachment that downloads becomes searchable', () async {
      final search = createTestSearch(
        db,
        client: MockClient(
          (_) async => http.Response('the transcript mentions kestanelik', 200),
        ),
      );
      addTearDown(search.dispose);
      await search.start(userId: testUser);

      await _noteWithAttachment(db, id: 'n1', title: 'Marble hearing');
      await search.indexNow();

      expect(await hitIds(search, 'Marble'), ['n1']);
      expect(await hitIds(search, 'kestanelik'), ['n1']);
    });

    test('a download that fails leaves the title searchable', () async {
      // One attempt is all the budget there is, so a failure that counted
      // against it would make the note stuck at once — which is the point:
      // a 503 must not count.
      final search = createTestSearch(
        db,
        client: MockClient((_) async => http.Response('down', 503)),
        maxTryCount: 1,
      );
      addTearDown(search.dispose);
      await search.start(userId: testUser);

      await _noteWithAttachment(db, id: 'n1', title: 'Marble hearing');
      final stats = await search.indexNow();

      expect(await hitIds(search, 'Marble'), ['n1']);
      expect(stats.failed, 1);
      // A server that is down is not the row's fault, so it keeps its budget
      // and never turns up in the stuck list.
      expect(await search.stuckDocuments(), isEmpty);
    });

    test('an attachment the server refuses ends up stuck', () async {
      final search = createTestSearch(
        db,
        client: MockClient((_) async => http.Response('no', 403)),
        maxTryCount: 2,
      );
      addTearDown(search.dispose);
      await search.start(userId: testUser);

      await _noteWithAttachment(db, id: 'n1', title: 'Marble hearing');
      await search.indexNow();
      await search.indexNow();

      final stuck = await search.stuckDocuments();
      expect(stuck.single.kind, 'notes');
      expect(stuck.single.id, 'n1');
      expect(stuck.single.lastError, contains('403'));
      // The title indexed before it got stuck is still findable.
      expect(await hitIds(search, 'Marble'), ['n1']);
    });

    test('retrying a stuck document tries the download again', () async {
      var refuse = true;
      final search = createTestSearch(
        db,
        client: MockClient(
          (_) async => refuse
              ? http.Response('no', 403)
              : http.Response('found the kestanelik', 200),
        ),
        maxTryCount: 2,
      );
      addTearDown(search.dispose);
      await search.start(userId: testUser);

      await _noteWithAttachment(db, id: 'n1', title: 'Marble hearing');
      await search.indexNow();
      await search.indexNow();
      expect(await search.stuckDocuments(), hasLength(1));

      refuse = false;
      await search.retryStuck();
      await search.indexNow();

      expect(await search.stuckDocuments(), isEmpty);
      expect(await hitIds(search, 'kestanelik'), ['n1']);
    });
  });

  test('the demo indexes its two synced kinds and the lab\'s three', () {
    expect(AppSearch.kinds, {
      'todos',
      'notes',
      'articles',
      'quotes',
      'messages',
    });
  });

  group('what the search screen asks for', () {
    Future<void> message({
      required String id,
      required String channel,
      required String body,
      DateTime? at,
    }) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: id,
            sender: 'Ayşe',
            body: body,
            channel: channel,
            updatedAt: at ?? DateTime.utc(2026),
          ),
        );

    test('the channel chips keep only the channels picked', () async {
      await message(id: 'm1', channel: 'genel', body: 'harbour lantern');
      await message(id: 'm2', channel: 'random', body: 'harbour meadow');
      await message(id: 'm3', channel: 'destek', body: 'harbour signal');
      await search.indexNow();

      expect((await hitIds(search, 'harbour')).toSet(), {'m1', 'm2', 'm3'});
      expect(await hitIds(search, 'harbour', scopes: {'random'}), ['m2']);
      expect(
        (await hitIds(search, 'harbour', scopes: {'random', 'destek'})).toSet(),
        {'m2', 'm3'},
      );
    });

    test('the channels are the ones the indexed messages are in', () async {
      await message(id: 'm1', channel: 'random', body: 'harbour lantern');
      await message(id: 'm2', channel: 'genel', body: 'harbour meadow');
      await message(id: 'm3', channel: 'random', body: 'harbour signal');
      expect(await search.scopesOf('messages'), isEmpty);

      await search.indexNow();

      expect(await search.scopesOf('messages'), ['genel', 'random']);
      expect(await search.watchScopesOf('messages').first, ['genel', 'random']);
    });

    test('sorting by recency puts the newest row first', () async {
      await message(
        id: 'old',
        channel: 'genel',
        body: 'harbour lantern',
        at: DateTime.utc(2026),
      );
      await message(
        id: 'new',
        channel: 'genel',
        body: 'harbour meadow',
        at: DateTime.utc(2026, 6),
      );
      await search.indexNow();

      expect(await hitIds(search, 'harbour', sort: SearchSort.recency), [
        'new',
        'old',
      ]);
    });

    test('a two-letter query is not run at all', () async {
      await todos.create(title: 'Ab initio', description: 'harbour lantern');
      await search.indexNow();

      final results = await search.search(const SearchQuery(text: 'ab'));

      // The trigram index has no tokens that short, and this app does not
      // turn on the `LIKE` fallback: it reads other columns and would
      // quietly answer a different question.
      expect(results.tooShort, isTrue);
      expect(results.isEmpty, isTrue);
    });

    test('a query and its unfolded spelling agree', () async {
      await todos.create(title: 'Çağrı listesi', description: 'ığdır yolu');
      await search.indexNow();

      // The three-letter minimum counts characters, not bytes: `çağ` is a
      // word the index can match.
      expect(await hitIds(search, 'çağ'), await hitIds(search, 'cag'));
      expect(await hitIds(search, 'çağ'), hasLength(1));
      expect(await hitIds(search, 'ığdır'), await hitIds(search, 'igdir'));
    });

    test('results() follows what is typed and answers an empty box', () async {
      await todos.create(title: 'Harbour inspection');
      await search.indexNow();

      final typed = StreamController<String>();
      final seen = search
          .results(typed.stream, kinds: {'todos'})
          .take(2)
          .toList();
      typed
        ..add('')
        ..add('harbour');

      final answers = await seen.timeout(const Duration(seconds: 5));
      await typed.close();

      expect(answers.first.isEmpty, isTrue, reason: 'an empty box finds all');
      expect(answers.last.hits.single.plainTitle, 'Harbour inspection');
    });
  });

  group('index state', () {
    test('counts the documents and says when it is up to date', () async {
      expect(
        await search.watchIndexState().first,
        const IndexState(documents: 0),
      );

      await todos.create(title: 'Counted todo');
      await search.indexNow();

      final state = await search.watchIndexState().first;
      expect(state.documents, 1);
      expect(state.queued, 0);
      expect(state.isUpToDate, isTrue);
    });

    test('rebuild writes every document again', () async {
      await todos.create(title: 'Counted todo');
      await notes.create(title: 'And a note');
      await search.indexNow();

      final stats = await search.rebuild();

      expect(stats.indexed, 2);
      expect(await hitIds(search, 'Counted'), hasLength(1));
    });
  });
}

/// A note that arrived from another device with an attachment waiting for it.
Future<void> _noteWithAttachment(
  AppDatabase db, {
  required String id,
  required String title,
}) => db
    .into(db.notes)
    .insert(
      Note(
        id: id,
        title: title,
        attachmentUrl: 'http://example.test/attachments/$id',
        updatedAt: DateTime.utc(2026, 4),
      ).toInsertable(),
      mode: InsertMode.insertOrReplace,
    );
