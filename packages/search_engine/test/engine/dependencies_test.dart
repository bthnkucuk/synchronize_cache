import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  group('a change to a child row re-indexes its parent', () {
    setUp(() async {
      db = openDatabase();
      search = engineFor(db, tables: [notesWithContent(db)]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'first note');
      await putNote(db, id: 'n2', title: 'second note');
      await search.indexNow();
    });

    test('a child that is inserted', () async {
      await putNode(db, id: 'x1', noteId: 'n1', body: 'about elephants');

      final stats = await search.indexNow();

      expect(stats.indexed, equals(1));
      expect(await hits(search, 'elephants'), equals(['n1']));
    });

    test('a child that changes', () async {
      await putNode(db, id: 'x1', noteId: 'n1', body: 'about elephants');
      await search.indexNow();

      await putNode(db, id: 'x1', noteId: 'n1', body: 'about penguins');
      await search.indexNow();

      expect(await hits(search, 'penguins'), equals(['n1']));
      expect(await hits(search, 'elephants'), isEmpty);
    });

    test('a child that is deleted', () async {
      await putNode(db, id: 'x1', noteId: 'n1', body: 'about elephants');
      await search.indexNow();

      await (db.delete(db.noteNodes)..where((t) => t.id.equals('x1'))).go();
      await search.indexNow();

      expect(await hits(search, 'elephants'), isEmpty);
      expect(
        await hits(search, 'first note'),
        equals(['n1']),
        reason: 'the note itself is still indexed',
      );
    });

    test('a child that moves to another parent re-indexes both', () async {
      await putNode(db, id: 'x1', noteId: 'n1', body: 'about elephants');
      await search.indexNow();
      expect(await hits(search, 'elephants'), equals(['n1']));

      await (db.update(db.noteNodes)..where((t) => t.id.equals('x1'))).write(
        const NoteNodesCompanion(noteId: Value('n2')),
      );
      final stats = await search.indexNow();

      expect(stats.indexed, equals(2), reason: 'both notes were rebuilt');
      expect(await hits(search, 'elephants'), equals(['n2']));
    });

    test(
      'a child of another user is queued for that user, not this one',
      () async {
        await putNote(db, id: 'n9', userId: 'u2', title: 'a note of u2');
        await putNode(
          db,
          id: 'x9',
          noteId: 'n9',
          userId: 'u2',
          body: 'about badgers',
        );

        expect((await search.indexNow()).isEmpty, isTrue);
        expect(
          (await queued(db)).map((r) => (r.kind, r.entityId, r.userId)),
          contains(('notes', 'n9', 'u2')),
        );

        await search.start(userId: 'u2');
        await search.indexNow();
        expect(await hits(search, 'badgers'), equals(['n9']));
      },
    );
  });

  test('a child table without a user column takes the owner from its '
      'parent', () async {
    // `tags` has no user column at all, so the trigger has to read the owner
    // from the note the child belongs to.
    db = openDatabase();
    search = engineFor(
      db,
      tables: [
        SearchableTable.of(
          db.notes,
          content: (note) async {
            final tag = await (db.select(
              db.tags,
            )..where((t) => t.id.equals(note.id))).getSingleOrNull();
            return tag?.label ?? '';
          },
          dependsOn: [SearchDependency(db.tags, parentId: db.tags.id)],
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note');
    await search.indexNow();

    await putTag(db, id: 'n1', label: 'about hedgehogs');

    expect(
      (await queued(db)).single.userId,
      equals('u1'),
      reason: 'the note belongs to u1, so its document does too',
    );
    await search.indexNow();
    expect(await hits(search, 'hedgehogs'), equals(['n1']));
  });

  test('a child detached by setting a nullable parentId to null re-indexes its '
      'old parent', () async {
    db = openDatabase();
    search = engineFor(
      db,
      tables: [
        SearchableTable.of(
          db.tags,
          content: (tag) async {
            final children = await (db.select(
              db.notes,
            )..where((n) => n.projectId.equals(tag.id))).get();
            return children.map((n) => n.title ?? '').join(' ');
          },
          dependsOn: [SearchDependency(db.notes, parentId: db.notes.projectId)],
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putTag(db, id: 'proj-1', label: 'Project One');
    await putNote(
      db,
      id: 'child-1',
      userId: '',
      projectId: 'proj-1',
      title: 'secret flamingo',
    );
    await search.indexNow();
    expect(await hits(search, 'flamingo'), equals(['proj-1']));

    await (db.update(db.notes)..where((n) => n.id.equals('child-1'))).write(
      const NotesCompanion(projectId: Value(null)),
    );
    await search.indexNow();

    expect(await hits(search, 'flamingo'), isEmpty);
  });

  test('a shared parent depending on a user-scoped child indexes once under '
      'the shared scope', () async {
    db = openDatabase();
    search = engineFor(
      db,
      tables: [
        SearchableTable.of(
          db.tags,
          content: (tag) async {
            final children = await (db.select(
              db.notes,
            )..where((n) => n.projectId.equals(tag.id))).get();
            return children.map((n) => n.title ?? '').join(' ');
          },
          dependsOn: [SearchDependency(db.notes, parentId: db.notes.projectId)],
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putTag(db, id: 'proj-1', label: 'Project Phoenix');
    await putNote(
      db,
      id: 'child-1',
      userId: 'u1',
      projectId: 'proj-1',
      title: 'phoenix memo',
    );
    await search.indexNow();
    expect(await hits(search, 'phoenix'), equals(['proj-1']));

    await (db.delete(db.tags)..where((t) => t.id.equals('proj-1'))).go();
    await search.indexNow();

    expect(await hits(search, 'phoenix'), isEmpty);
  });

  group('dependency triggers', () {
    setUp(() {
      db = openDatabase();
      search = engineFor(db, tables: [notesWithContent(db)]);
    });

    test('are installed for the child table', () async {
      await search.start(userId: 'u1');

      expect(
        (await triggersOf(db)).map((t) => t.name),
        containsAll([
          'search_engine__note_nodes__to__project_notes__ai',
          'search_engine__note_nodes__to__project_notes__au',
          'search_engine__note_nodes__to__project_notes__ad',
        ]),
      );
    });

    test('are put back when one goes missing, and a second start changes '
        'nothing', () async {
      await search.start(userId: 'u1');
      final before = await triggersOf(db);

      await search.start(userId: 'u1');
      expect(await triggersOf(db), equals(before));

      await db.customStatement(
        'DROP TRIGGER "search_engine__note_nodes__to__project_notes__ai"',
      );
      await search.start(userId: 'u1');

      await putNote(db, id: 'n1', title: 'a note');
      await search.indexNow();
      await putNode(db, id: 'x1', noteId: 'n1', body: 'about otters');
      await search.indexNow();
      expect(await hits(search, 'otters'), equals(['n1']));
    });

    test('are dropped when the dependency is dropped', () async {
      await search.start(userId: 'u1');

      final withoutNodes = engineFor(
        db,
        tables: [notesWithContent(db, dependsOnNodes: false)],
      );
      await withoutNodes.start(userId: 'u1');

      expect(
        (await triggersOf(db)).map((t) => t.name),
        isNot(contains('search_engine__note_nodes__to__project_notes__ai')),
      );
    });
  });

  group('SearchDependency', () {
    setUp(() {
      db = openDatabase();
    });

    test('refuses a parentId that belongs to another table', () {
      expect(
        () => SearchDependency(db.noteNodes, parentId: db.notes.id),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '$e',
            'message',
            contains('not of the dependency "note_nodes"'),
          ),
        ),
      );
    });
  });
}
