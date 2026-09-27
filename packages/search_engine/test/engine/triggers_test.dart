import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  group('a started engine sees every write', () {
    setUp(() async {
      db = openDatabase();
      search = engineFor(db);
      await search.start(userId: 'u1');
    });

    test('a kind that is not the table name is indexed live', () async {
      await putNote(db, id: 'n1', title: 'quarterly review');

      final stats = await search.indexNow();

      expect(stats.indexed, equals(1));
      expect(
        await hits(search, 'quarterly', kinds: const {'notes'}),
        equals(['n1']),
      );
    });

    test('a replaced row — what a pull writes — is re-indexed', () async {
      await putNote(db, id: 'n1', title: 'first title');
      await search.indexNow();

      await putNote(db, id: 'n1', title: 'second title');
      await search.indexNow();

      expect(await hits(search, 'second'), equals(['n1']));
      expect(await hits(search, 'first'), isEmpty);
    });

    test('an updated row is re-indexed', () async {
      await putNote(db, id: 'n1', title: 'before');
      await search.indexNow();

      await (db.update(db.notes)..where((t) => t.id.equals('n1'))).write(
        const NotesCompanion(title: Value('after')),
      );
      await search.indexNow();

      expect(await hits(search, 'after'), equals(['n1']));
      expect(await hits(search, 'before'), isEmpty);
    });

    test('a hard delete removes the hit', () async {
      await putNote(db, id: 'n1', title: 'disappearing note');
      await search.indexNow();
      expect(await hits(search, 'disappearing'), equals(['n1']));

      await (db.delete(db.notes)..where((t) => t.id.equals('n1'))).go();
      final stats = await search.indexNow();

      expect(stats.removed, equals(1));
      expect(await hits(search, 'disappearing'), isEmpty);
    });

    test('a soft delete removes the hit', () async {
      await putNote(db, id: 'n1', title: 'archived note');
      await search.indexNow();

      await putNote(
        db,
        id: 'n1',
        title: 'archived note',
        deletedAt: DateTime.utc(2026, 2, 2),
      );
      final stats = await search.indexNow();

      expect(stats.removed, equals(1));
      expect(await hits(search, 'archived'), isEmpty);
    });

    test('a local soft delete removes the hit as well', () async {
      await putNote(db, id: 'n1', title: 'pending deletion');
      await search.indexNow();

      await putNote(
        db,
        id: 'n1',
        title: 'pending deletion',
        deletedAtLocal: DateTime.utc(2026, 2, 2),
      );
      await search.indexNow();

      expect(await hits(search, 'pending'), isEmpty);
    });

    test('a wipe of the table removes every hit of it', () async {
      for (final id in ['n1', 'n2', 'n3']) {
        await putNote(db, id: id, title: 'note $id about foxes');
      }
      await search.indexNow();
      expect(await hits(search, 'foxes'), hasLength(3));

      await db.customStatement('DELETE FROM project_notes');
      final stats = await search.indexNow();

      expect(stats.removed, equals(3));
      expect(await hits(search, 'foxes'), isEmpty);
    });

    test('an update that touches nothing searchable queues nothing', () async {
      await putNote(db, id: 'n1', title: 'a note', description: 'about foxes');
      await search.indexNow();
      expect(await queued(db), isEmpty);

      // `project_id` is declared as the scope, `title` and `description` as
      // the text — `deleted_at_local` is watched too. Nothing else is.
      await (db.update(db.notes)..where((t) => t.id.equals('n1'))).write(
        NotesCompanion(updatedAt: Value(DateTime.utc(2027))),
      );
      expect(
        await queued(db),
        hasLength(1),
        reason: 'updated_at is stored with the document, so it counts',
      );
      await search.indexNow();

      await db.customStatement(
        'UPDATE project_notes SET user_id = user_id WHERE id = ?',
        ['n1'],
      );

      expect(
        await queued(db),
        isEmpty,
        reason: 'an update that changes nothing must not queue the row',
      );
    });

    test('a table with a callback is queued whatever changed', () async {
      final withCallback = engineFor(
        db,
        tables: [articlesOf(db)],
        config: quiet,
      );
      await withCallback.start(userId: 'u1');
      await putArticle(db, id: 'a1', headline: 'an article');
      await withCallback.indexNow();
      expect(await queued(db), isEmpty);

      await db.customStatement(
        'UPDATE articles SET user_id = user_id WHERE id = ?',
        ['a1'],
      );

      expect(
        await queued(db),
        hasLength(1),
        reason: 'what a callback reads is none of the triggers business',
      );
    });

    test('a row that moves to another user loses its old document', () async {
      await putNote(db, id: 'n1', title: 'moving note');
      await search.indexNow();
      expect(await hits(search, 'moving'), equals(['n1']));

      await (db.update(db.notes)..where((t) => t.id.equals('n1'))).write(
        const NotesCompanion(userId: Value('u2')),
      );
      await search.indexNow();

      expect(await hits(search, 'moving'), isEmpty);
    });

    test('a write drift knows nothing about is indexed at the next '
        'indexNow()', () async {
      await db.customStatement(
        'INSERT INTO project_notes (id, user_id, title, updated_at) '
        'VALUES (?, ?, ?, ?)',
        ['raw', 'u1', 'written by raw sql', '2026-01-01T00:00:00.000Z'],
      );

      expect(await queued(db), hasLength(1));
      await search.indexNow();

      expect(await hits(search, 'raw sql'), equals(['raw']));
    });

    test('a row of a table without a user column is indexed once, for '
        'everybody', () async {
      await putTag(db, id: 't1', label: 'urgent');
      await search.indexNow();

      final row = await db.select(db.searchLookup).getSingle();
      expect(row.userId, isEmpty);
      expect(await hits(search, 'urgent', userId: 'somebody-else'), ['t1']);
    });
  });

  group('trigger reconciliation', () {
    setUp(() {
      db = openDatabase();
      search = engineFor(db);
    });

    test('start installs three triggers per registered table', () async {
      await search.start(userId: 'u1');

      expect(
        (await triggersOf(db)).map((t) => t.name),
        equals([
          'search_engine__articles__ad',
          'search_engine__articles__ai',
          'search_engine__articles__au',
          'search_engine__project_notes__ad',
          'search_engine__project_notes__ai',
          'search_engine__project_notes__au',
          'search_engine__tags__ad',
          'search_engine__tags__ai',
          'search_engine__tags__au',
        ]),
      );
    });

    test('a stale search_engine trigger is dropped', () async {
      await db.customStatement(
        'CREATE TRIGGER "search_engine__gone__ai" AFTER INSERT ON '
        '"project_notes" BEGIN SELECT 1; END',
      );

      await search.start(userId: 'u1');

      expect(
        (await triggersOf(db)).map((t) => t.name),
        isNot(contains('search_engine__gone__ai')),
      );
    });

    test('a trigger that was lost with its table comes back', () async {
      await search.start(userId: 'u1');
      await db.customStatement(
        'DROP TRIGGER "search_engine__project_notes__ai"',
      );

      await search.start(userId: 'u1');

      expect(
        (await triggersOf(db)).map((t) => t.name),
        contains('search_engine__project_notes__ai'),
      );
      await putNote(db, id: 'n1', title: 'back in business');
      await search.indexNow();
      expect(await hits(search, 'business'), equals(['n1']));
    });

    test('a second start leaves every trigger exactly as it was', () async {
      await search.start(userId: 'u1');
      final before = await triggersOf(db);

      await search.start(userId: 'u2');

      // Same rowids: no trigger was dropped and written again.
      expect(await triggersOf(db), equals(before));
    });

    test('triggers stay behind after stop, so writes made while nobody is '
        'signed in are queued', () async {
      await search.start(userId: 'u1');
      await search.stop();

      await putNote(db, id: 'n1', title: 'written while signed out');

      expect(await queued(db), hasLength(1));
      await search.start(userId: 'u1');
      await search.indexNow();
      expect(await hits(search, 'signed out'), equals(['n1']));
    });
  });
}
