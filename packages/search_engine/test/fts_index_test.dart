// The storage under the engine: one FTS5 table per kind, written and read
// through the transport. A search of one kind must read that kind's table
// and nothing else — the reason the tables were split up in the first place.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/fts_query.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:test/test.dart';

import 'support/cost.dart';
import 'support/harness.dart';
import 'support/test_database.dart';

/// Remembers the statements that reached SQLite.
class _Statements extends QueryInterceptor {
  final List<String> selects = [];

  void reset() => selects.clear();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  late TestDatabase db;
  late DriftFtsSearchTransport index;

  SearchDocument document({
    String id = 'r1',
    String kind = 'notes',
    String userId = 'u',
    String title = 'Hello world',
    String description = 'A friendly greeting',
    String content = 'Lorem ipsum dolor sit amet',
    String? scope,
    DateTime? updatedAt,
  }) => SearchDocument(
    originalId: id,
    userId: userId,
    kind: kind,
    title: title,
    description: description,
    content: content,
    scope: scope,
    updatedAt: updatedAt,
  );

  Future<void> upsert(
    SearchDocument doc, {
    DriftFtsSearchTransport? target,
    bool keepContent = false,
  }) =>
      (target ?? index).writeAll([SearchUpsert(doc, keepContent: keepContent)]);

  Future<void> upsertContent({
    required String originalId,
    required String kind,
    required String userId,
    required String content,
  }) => index.writeAll([
    SearchContentWrite(
      originalId: originalId,
      kind: kind,
      userId: userId,
      content: content,
    ),
  ]);

  Future<void> delete({
    required String originalId,
    required String kind,
    required String userId,
    DriftFtsSearchTransport? target,
  }) => (target ?? index).writeAll([
    SearchDelete(originalId: originalId, kind: kind, userId: userId),
  ]);

  Future<List<String>> found(
    String query, {
    String userId = 'u',
    List<String> kinds = const ['notes', 'article'],
    int offset = 0,
    int limit = 50,
  }) async {
    final results = await index.search(
      SearchQuery(text: query, offset: offset, limit: limit),
      userId: userId,
      kinds: kinds,
    );
    return [for (final hit in results.hits) hit.id];
  }

  setUp(() async {
    db = openDatabase();
    index = DriftFtsSearchTransport(db);
    await index.prepare({'notes', 'article'}, userId: 'u');
  });

  group('one table per kind and user', () {
    test('a table appears with the first document of a kind and user, and '
        'nothing else is created', () async {
      expect(
        await documentTables(db),
        isEmpty,
        reason: 'prepared, not written',
      );

      await upsert(document());
      await upsert(document(id: 'a1', kind: 'article'));
      await upsert(document(id: 'theirs', userId: 'other'));

      expect(
        await documentTables(db),
        unorderedEquals(<String>[
          'global_search__notes__u75__g0',
          'global_search__article__u75__g0',
          // `other` in hex: an id may hold anything, an identifier may not.
          'global_search__notes__u6f74686572__g0',
        ]),
      );
    });

    test('a search reads the tables of its user and the shared one, never '
        "another user's", () async {
      final counter = _Statements();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final scoped = DriftFtsSearchTransport(watched);
      await scoped.prepare({'notes', 'tags'}, userId: 'u');
      await upsert(document(title: 'a note about foxes'), target: scoped);
      await upsert(
        document(id: 'theirs', userId: 'other', title: 'their foxes'),
        target: scoped,
      );
      await upsert(
        document(id: 't1', kind: 'tags', userId: '', title: 'foxes tag'),
        target: scoped,
      );
      counter.reset();

      final results = await scoped.search(
        const SearchQuery(text: 'foxes'),
        userId: 'u',
        kinds: const ['notes', 'tags'],
      );

      expect(results.hits.map((hit) => hit.id), unorderedEquals(['r1', 't1']));
      final documents = [
        for (final statement in counter.selects)
          if (statement.contains('global_search__')) statement,
      ];
      expect(documents.join(' '), isNot(contains('u6f74686572')));
      expect(documents.join(' '), contains('global_search__notes__u75__g0'));
      expect(documents.join(' '), contains('global_search__tags__shared__g0'));
    });

    test('a search of one kind reads that kind and no other', () async {
      final counter = _Statements();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final scoped = DriftFtsSearchTransport(watched);
      await scoped.prepare({'notes', 'article'}, userId: 'u');
      await upsert(document(title: 'a note about foxes'), target: scoped);
      await upsert(
        document(id: 'a1', kind: 'article', title: 'an article about foxes'),
        target: scoped,
      );
      counter.reset();

      final results = await scoped.search(
        const SearchQuery(text: 'foxes'),
        userId: 'u',
        kinds: const ['notes'],
      );

      expect(results.hits.map((hit) => hit.id), equals(['r1']));
      // The page, which carries the total, and its highlights — two
      // statements, both about one table. (The third is the one read that
      // says which generation of it is live.)
      final documents = [
        for (final statement in counter.selects)
          if (statement.contains('global_search__')) statement,
      ];
      expect(documents, hasLength(2));
      for (final statement in documents) {
        expect(statement, contains('global_search__notes__u75__g0'));
        expect(statement, isNot(contains('global_search__article__u75__g0')));
      }
      expect([
        for (final statement in counter.selects)
          if (statement.contains('search_index')) statement,
      ], hasLength(1));
    });

    test('a search of every kind reads them all', () async {
      await upsert(document(title: 'a note about foxes'));
      await upsert(
        document(id: 'a1', kind: 'article', title: 'an article about foxes'),
      );

      expect(await found('foxes'), unorderedEquals(['r1', 'a1']));
      final results = await index.search(
        const SearchQuery(text: 'foxes'),
        userId: 'u',
        kinds: const ['notes', 'article'],
      );
      expect(
        results.groups.map((group) => group.kind),
        equals(['notes', 'article']),
      );
    });

    test('a kind that is no longer registered loses its tables and its '
        'lookup rows', () async {
      await upsert(document(id: 'a1', kind: 'article', title: 'gone'));
      await upsert(document(title: 'kept'));

      await index.prepare({'notes'}, userId: 'u');

      expect(
        await documentTables(db),
        equals(['global_search__notes__u75__g0']),
      );
      expect(
        (await db.select(db.searchLookup).get()).map((row) => row.originalId),
        equals(['r1']),
      );
    });
  });

  group('writing documents', () {
    test('an upsert is findable and replaces what was there', () async {
      await upsert(document(title: 'Original title'));
      expect(await found('Original'), equals(['r1']));

      await upsert(document(title: 'Updated title'));

      expect(await found('Original'), isEmpty);
      expect(await found('Updated'), equals(['r1']));
    });

    test('keepContent preserves the content the content pass wrote', () async {
      await upsert(
        document(title: 'old title', content: 'the whole transcript'),
      );

      await upsert(
        document(title: 'new title', content: ''),
        keepContent: true,
      );

      expect(await found('new title'), equals(['r1']));
      expect(await found('transcript'), equals(['r1']));
    });

    test('SearchContentWrite replaces only the content', () async {
      await upsert(document(title: 'a meeting'), keepContent: true);

      await upsertContent(
        originalId: 'r1',
        kind: 'notes',
        userId: 'u',
        content: 'the minutes of the meeting',
      );

      expect(await found('minutes'), equals(['r1']));
      expect(await found('a meeting'), equals(['r1']));
    });

    test('scope and updated_at are stored beside the document', () async {
      final updatedAt = DateTime.utc(2026, 9, 21, 10, 30);
      await upsert(document(scope: 'project-1', updatedAt: updatedAt));

      final row = await db.select(db.searchLookup).getSingle();
      expect(row.scope, equals('project-1'));
      expect(row.updatedAtMs, equals(updatedAt.millisecondsSinceEpoch));
      expect(row.generation, isZero);
    });

    test('delete removes a document, and an unknown one is a no-op', () async {
      await upsert(document());
      await delete(originalId: 'r1', kind: 'notes', userId: 'u');

      expect(await found('Hello'), isEmpty);
      await expectLater(
        delete(originalId: 'nothing', kind: 'notes', userId: 'u'),
        completes,
      );
    });

    test('deleteKind and deleteUser take exactly what they say', () async {
      await upsert(document(id: 'mine'));
      await upsert(document(id: 'theirs', userId: 'other'));
      await upsert(document(id: 'a1', kind: 'article'));

      await index.deleteKind(userId: 'u', kind: 'notes');
      expect(await found('Hello'), equals(['a1']));
      expect(await found('Hello', userId: 'other'), equals(['theirs']));

      await index.deleteUser(userId: 'other');
      expect(await found('Hello', userId: 'other'), isEmpty);
    });

    test(
      'ten concurrent upserts of one key leave exactly one document',
      () async {
        await Future.wait<void>([
          for (var i = 0; i < 10; i++) upsert(document(title: 'version $i')),
        ]);

        expect(await found('version'), equals(['r1']));
      },
    );
  });

  group('reading', () {
    setUp(() async {
      for (var i = 0; i < 5; i++) {
        await upsert(document(id: 'r$i', title: 'foxy match $i'));
      }
    });

    test('results are paged', () async {
      final first = await found('foxy', limit: 2);
      final second = await found('foxy', limit: 2, offset: 2);

      expect(first, hasLength(2));
      expect(second, hasLength(2));
      expect(first, isNot(equals(second)));
    });

    test('a blank query finds nothing', () async {
      expect(await found(''), isEmpty);
      expect(await found('   '), isEmpty);
    });

    test('documents of another user are not returned', () async {
      await upsert(document(id: 'theirs', userId: 'other'));

      expect(await found('Hello'), isEmpty);
      expect(await found('Hello', userId: 'other'), equals(['theirs']));
    });

    test('documents without a user are shared', () async {
      await upsert(document(id: 'shared', userId: '', title: 'shared'));

      for (final user in ['u', 'other']) {
        expect(await found('shared', userId: user), equals(['shared']));
      }
    });

    test('quotes, parentheses and asterisks stay literal text', () async {
      await upsert(document(id: 'q1', title: 'say "hello" world'));

      expect(await found('"hello"'), equals(['q1']));
      await expectLater(found('(parens)'), completion(isEmpty));
      await expectLater(found('*star*'), completion(isEmpty));
    });

    test('every word of a query has to be somewhere in the document', () async {
      await upsert(
        document(id: 'both', title: 'mountain', description: 'meeting'),
      );

      expect(await found('mountain meeting'), equals(['both']));
      expect(await found('mountain kitchen'), isEmpty);
    });

    test('changes emits on every write for its kind', () async {
      final quick = DriftFtsSearchTransport(db);
      await quick.prepare({'notes', 'article'}, userId: 'u');
      var notifications = 0;
      final pages = <int>[];
      Future<void> recordPage() async {
        final page = await quick.search(
          const SearchQuery(text: 'watched'),
          userId: 'u',
          kinds: const ['notes'],
        );
        pages.add(page.hits.length);
      }

      await recordPage();
      final subscription = quick.changes(const ['notes']).listen((_) {
        notifications++;
        recordPage();
      });
      addTearDown(subscription.cancel);

      await upsert(
        document(id: 'w1', title: 'watched one'),
        target: quick,
      );
      await pumpEventQueue();
      await delete(originalId: 'w1', kind: 'notes', userId: 'u', target: quick);
      await pumpEventQueue();

      expect(notifications, equals(2));
      expect(pages, equals(<int>[0, 1, 0]));
    });
  });

  group('a page and its total', () {
    /// A kind with [rows] documents of `u` that all match "river".
    Future<void> riverDocuments(int rows) async {
      // One document creates the table of `u`; the rows are written straight
      // into it, with rowids of their own, so it goes again.
      await upsert(document(id: 'seed', title: 'river'));
      await delete(originalId: 'seed', kind: 'notes', userId: 'u');
      await db.customStatement(
        'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
        'WHERE i < ?) '
        'INSERT INTO search_lookup (original_id, kind, user_id, generation, '
        "updated_at_ms) SELECT 'n' || i, 'notes', 'u', 0, i FROM n",
        [rows],
      );
      await db.customStatement(
        'INSERT INTO global_search__notes__u75__g0 (rowid, title, '
        "description, content) SELECT id, 'note ' || original_id || "
        "' about the river', 'a description', '' FROM search_lookup "
        "WHERE kind = 'notes' AND user_id = 'u' ORDER BY id",
      );
    }

    FtsQuery river() => FtsQuery(
      query: const SearchQuery(text: 'river'),
      userId: 'u',
      kind: 'notes',
      branches: const [
        (table: 'global_search__notes__u75__g0', generation: 0, scope: 'u'),
      ],
      terms: searchableTerms(const QueryFolding(), 'river'),
      config: const SearchConfig(),
    );

    test('the page carries the total, counted from the index alone', () async {
      await riverDocuments(50);
      final page = river().page();

      final plan = (await planOf(db, page)).join(' | ');
      final rows = await db
          .customSelect(page.sql, variables: page.variables)
          .get();

      expect(
        'VIRTUAL TABLE'.allMatches(plan),
        hasLength(2),
        reason: 'one MATCH for the page, one for its count',
      );
      expect(
        page.sql,
        contains('(SELECT COUNT(*) FROM global_search__notes__u75__g0 WHERE '),
        reason: 'the count reads no lookup row',
      );
      expect(rows, hasLength(20), reason: 'the page is the page');
      expect(rows.map((row) => row.read<int>('total')).toSet(), equals({50}));
    });

    test('at 20,000 matches the page with its total from the index costs '
        'less than with a window over its own match', () async {
      await riverDocuments(20000);
      final page = river().page();
      // What the page ran before: the total as a window over the match,
      // computed by SQLite before it applies the limit.
      final total = page.sql.substring(
        page.sql.indexOf('((SELECT COUNT(*)'),
        page.sql.indexOf(' AS total'),
      );
      final windowed = (
        sql: page.sql.replaceFirst(total, 'COUNT(*) OVER ()'),
        variables: page.variables.sublist(1),
      );
      expect(windowed.sql, contains('COUNT(*) OVER () AS total'));
      // And a count of its own, over the lookup join the page uses.
      final counted = (
        sql:
            'SELECT COUNT(*) AS total'
            '${windowed.sql.substring(windowed.sql.indexOf(' FROM ('), windowed.sql.indexOf(' ORDER BY '))}',
        variables: windowed.variables.sublist(0, windowed.variables.length - 2),
      );
      final carried =
          (await db.customSelect(page.sql, variables: page.variables).get())
              .first
              .read<int>('total');
      final joined =
          (await db
                  .customSelect(counted.sql, variables: counted.variables)
                  .getSingle())
              .read<int>('total');
      expect(carried, equals(joined), reason: 'every row has its lookup row');

      final (fromIndex, window) = await compareMedians(
        () => run(db, page),
        () => run(db, windowed),
      );

      // 5.0 against 7.5 ms here: a window materializes every matching row
      // before the page is cut from it, a count from the index reads none.
      expect(fromIndex, lessThan(window));
      // Information only.
      // ignore: avoid_print
      print(
        'a page and its total at $carried matches: counted from the index '
        '${fromIndex.inMicroseconds / 1000} ms, as a window over the match '
        '${window.inMicroseconds / 1000} ms',
      );
    });
  });

  group('resetSearchSchema', () {
    test('turns a database of the old layout into the new one', () async {
      // What version 0.2 left behind: one shared FTS5 table with shadow
      // columns, the pending queue and the cursors.
      await db.customStatement('DROP TABLE search_lookup');
      await db.customStatement(
        'CREATE VIRTUAL TABLE global_search USING fts5(original_id, kind, '
        'user_id, title, description, content, title_normalized, '
        'description_normalized, content_normalized)',
      );
      await db.customStatement(
        'CREATE TABLE search_lookup (original_id TEXT NOT NULL, kind TEXT '
        'NOT NULL, user_id TEXT NOT NULL, fts_rowid INTEGER NOT NULL, '
        'PRIMARY KEY (original_id, kind, user_id))',
      );
      await db.customStatement(
        'CREATE TABLE pending_search_items (id TEXT NOT NULL PRIMARY KEY)',
      );

      await db.upgradeSearchSchema();

      final tables = await _tableNames(db);
      expect(tables, isNot(contains('global_search')));
      expect(tables, isNot(contains('pending_search_items')));
      expect(tables, containsAll(['search_lookup', 'search_index']));
      expect(await documentTables(db), isEmpty);

      // And the engine fills it again.
      final search = engineFor(db, tables: [db.notes]);
      await putNote(db, id: 'n1', title: 'after the migration');
      await search.start(userId: 'u1');
      await search.indexNow();
      expect(await hits(search, 'after the migration'), equals(['n1']));
    });
  });
}

Future<Set<String>> _tableNames(TestDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
      .get();
  return {for (final row in rows) row.read<String>('name')};
}
