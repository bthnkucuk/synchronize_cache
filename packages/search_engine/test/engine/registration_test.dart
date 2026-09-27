import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

Matcher _argumentErrorSaying(String fix) =>
    throwsA(isA<ArgumentError>().having((e) => '$e', 'message', contains(fix)));

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  group('what the constructor refuses, and what it says to do', () {
    test('a database without SearchDatabaseMixin', () {
      final unmixed = UnmixedDatabase();
      addTearDown(unmixed.close);

      expect(
        () => SearchEngine(db: unmixed, tables: const []),
        _argumentErrorSaying('with SearchDatabaseMixin'),
      );
    });

    test('two tables under one kind', () {
      expect(
        () => SearchEngine(
          db: db,
          tables: [
            db.notes,
            SearchableTable.of(db.tags, kind: 'notes'),
          ],
        ),
        _argumentErrorSaying('another searchKind'),
      );
    });

    test('one table under two kinds', () {
      expect(
        () => SearchEngine(
          db: db,
          tables: [
            db.notes,
            SearchableTable.of(db.notes, kind: 'other'),
          ],
        ),
        _argumentErrorSaying('registered twice'),
      );
    });

    test('a table without the id column', () {
      expect(
        () => SearchEngine(db: db, tables: [db.boards]),
        _argumentErrorSaying('override searchIdColumn'),
      );
    });

    test('a SearchText column that belongs to another table', () {
      borrowedTagTitle = db.notes.title;
      addTearDown(() => borrowedTagTitle = null);

      expect(
        () => SearchEngine(db: db, tables: [db.tags]),
        _argumentErrorSaying('not the indexed table "tags"'),
      );
    });

    test('a kind that cannot be part of a table name', () {
      expect(
        () => SearchEngine(
          db: db,
          tables: [SearchableTable.of(db.notes, kind: 'project notes')],
        ),
        _argumentErrorSaying('letters, digits and underscores'),
      );
    });
  });

  group('SearchableTable.of', () {
    test('overrides only what it names', () async {
      final search = engineFor(
        db,
        tables: [
          SearchableTable.of(
            db.notes,
            kind: 'my_notes',
            scope: (note) => 'fixed-scope',
          ),
        ],
      );
      await search.start(userId: 'u1');
      await putNote(
        db,
        id: 'n1',
        title: 'from the column',
        projectId: 'from the row',
      );

      await search.indexNow();

      expect(
        await hits(search, 'from the column', kinds: const {'my_notes'}),
        equals(['n1']),
        reason: 'the title column the table declares is still used',
      );
      final document = await db.select(db.searchLookup).getSingle();
      expect(document.kind, equals('my_notes'));
      expect(document.scope, equals('fixed-scope'));
    });

    test('include keeps a row out of the index and takes its document away '
        'when it stops qualifying', () async {
      final search = engineFor(db);
      await search.start(userId: 'u1');
      await putArticle(db, id: 'a1', headline: 'a visible article');
      await putArticle(
        db,
        id: 'a2',
        headline: 'an archived article',
        archived: true,
      );

      await search.indexNow();
      expect(await hits(search, 'article'), equals(['a1']));

      await putArticle(
        db,
        id: 'a1',
        headline: 'a visible article',
        archived: true,
      );
      final stats = await search.indexNow();

      expect(stats.removed, equals(1));
      expect(await hits(search, 'article'), isEmpty);
    });

    test('a callback wins over the column it replaces', () async {
      final search = engineFor(
        db,
        tables: [articlesOf(db, title: (row) => 'title from the callback')],
      );
      await search.start(userId: 'u1');
      await putArticle(db, id: 'a1', headline: 'headline in the row');

      await search.indexNow();

      expect(await hits(search, 'from the callback'), equals(['a1']));
    });
  });
}
