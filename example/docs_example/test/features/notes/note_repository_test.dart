import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/data/note_sync.dart';
import 'package:drift/drift.dart' show InvalidDataException, Value;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

/// The notes of one user — the same rules as the todos, and an attachment
/// that no edit made here may lose.
void main() {
  late AppDatabase db;
  late NoteRepository repo;

  setUp(() {
    db = createTestDatabase();
    repo = NoteRepository(db, noteSyncTable(db), userId: 'alice');
  });

  tearDown(() => db.close());

  Future<List<Map<String, Object?>>> outbox() async {
    final rows = await db
        .customSelect(
          'SELECT entity_id, op, base_updated_at, changed_fields '
          'FROM sync_outbox ORDER BY ts, rowid',
        )
        .get();
    return [
      for (final row in rows)
        {
          'id': row.read<String>('entity_id'),
          'op': row.read<String>('op'),
          'base': row.readNullable<int>('base_updated_at'),
          'changed': row.readNullable<String>('changed_fields'),
        },
    ];
  }

  group('create', () {
    test('stores the note and queues a create with no base version', () async {
      final note = await repo.create(title: 'Groceries', body: 'Milk');

      expect((await repo.getById(note.id))!.title, 'Groceries');
      expect(note.userId, 'alice');
      final queued = await outbox();
      expect(queued.single['op'], 'upsert');
      // No base: the server has never seen this row.
      expect(queued.single['base'], isNull);
    });

    test('a new note is not deleted and not pinned by default', () async {
      final note = await repo.create(title: 'Plain');

      expect(note.pinned, isFalse);
      expect(note.deletedAt, isNull);
      expect(note.deletedAtLocal, isNull);
    });

    // What the form and the backend stop at has to be exactly what the
    // table stores — see the same test for todos.
    test('stores a title of Note.maxTitleLength characters and not one '
        'more', () async {
      final longest = await repo.create(title: 'x' * Note.maxTitleLength);
      expect((await repo.getById(longest.id))!.title, hasLength(255));

      await expectLater(
        repo.create(title: 'x' * (Note.maxTitleLength + 1)),
        throwsA(isA<InvalidDataException>()),
      );
    });
  });

  group('update', () {
    test('queues the edited fields and the version it was based on', () async {
      final note = await repo.create(title: 'Groceries', body: 'Milk');
      await db.customStatement('DELETE FROM sync_outbox');

      await repo.update(note, title: 'Shopping', body: const Value('Milk'));

      final queued = await outbox();
      expect(queued.single['op'], 'upsert');
      expect(queued.single['base'], isNotNull);
      expect(queued.single['changed'], contains('title'));
      expect(queued.single['changed'], isNot(contains('body')));
    });

    test('clearing the body really clears it', () async {
      final note = await repo.create(title: 'Groceries', body: 'Milk');

      final updated = await repo.update(note, body: const Value(null));

      expect(updated.body, isNull);
      expect((await repo.getById(note.id))!.body, isNull);
    });

    test('togglePinned flips the flag and keeps the body', () async {
      final note = await repo.create(title: 'Groceries', body: 'Milk');

      final pinned = await repo.togglePinned(note);

      expect(pinned.pinned, isTrue);
      expect(pinned.body, 'Milk');
    });

    // Like todos: two windows of one device, each form holding the note as
    // it was when it opened.
    test('two windows editing different fields keep both edits', () async {
      final note = await repo.create(title: 'Groceries', body: 'Milk');
      final window1 = (await repo.getById(note.id))!;
      final window2 = (await repo.getById(note.id))!;

      await repo.update(
        window1,
        title: 'Shopping',
        body: Value(window1.body),
        pinned: window1.pinned,
      );
      await repo.update(
        window2,
        title: window2.title,
        body: const Value('Milk, bread'),
        pinned: window2.pinned,
      );

      final row = (await repo.getById(note.id))!;
      expect(row.title, 'Shopping');
      expect(row.body, 'Milk, bread');
    });

    test('an edit of a note deleted meanwhile is refused', () async {
      final note = await repo.create(title: 'Doomed');
      await repo.delete(note);

      await expectLater(repo.update(note, title: 'Too late'), throwsStateError);
    });
  });

  group('delete', () {
    test('soft-deletes locally and queues a delete', () async {
      final note = await repo.create(title: 'Groceries');
      await db.customStatement('DELETE FROM sync_outbox');

      await repo.delete(note);

      final row = await repo.getById(note.id);
      expect(row, isNotNull, reason: 'the row stays until the server agrees');
      expect(row!.deletedAtLocal, isNotNull);
      final queued = await outbox();
      expect(queued.single['op'], 'delete');
      expect(queued.single['base'], isNotNull);
    });

    test('a deleted note disappears from the list', () async {
      final note = await repo.create(title: 'Groceries');
      await repo.delete(note);

      expect(await repo.getAll(), isEmpty);
      expect(await repo.watchAll().first, isEmpty);
    });
  });

  group('attachments', () {
    /// A note that arrived from another device with a document behind it.
    Future<Note> withAttachment() async {
      final note = Note(
        id: 'n1',
        title: 'Marble hearing',
        attachmentUrl: 'http://localhost:8080/attachments/n1',
        updatedAt: DateTime.utc(2026, 4),
      );
      await db.into(db.notes).insert(note.toInsertable());
      return note;
    }

    test('an edit made here keeps the attachment', () async {
      final note = await withAttachment();

      final updated = await repo.update(note, title: 'Marble minutes');

      expect(updated.attachmentUrl, note.attachmentUrl);
      expect((await repo.getById('n1'))!.attachmentUrl, note.attachmentUrl);
    });

    test('an attachment that arrived while the form was open is '
        'kept', () async {
      final note = await repo.create(title: 'Interview');
      final shown = (await repo.getById(note.id))!;
      // Meanwhile a pull brings the address of a document another device
      // attached to it.
      const url = 'http://localhost:8080/attachments/interview';
      await (db.update(db.notes)..where((n) => n.id.equals(note.id))).write(
        const NotesCompanion(attachmentUrl: Value(url)),
      );

      await repo.update(
        shown,
        title: 'Interview notes',
        body: Value(shown.body),
        pinned: shown.pinned,
      );

      expect((await repo.getById(note.id))!.attachmentUrl, url);
    });

    test('the payload sent to the server still names the attachment', () async {
      final note = await withAttachment();
      await db.customStatement('DELETE FROM sync_outbox');

      await repo.update(note, title: 'Marble minutes');

      final payload = await db
          .customSelect('SELECT payload FROM sync_outbox')
          .getSingle();
      // The server keeps the attachment of a write that does not mention
      // `attachment_url` — and drops it for one that mentions it as null.
      expect(payload.read<String>('payload'), contains(note.attachmentUrl!));
    });
  });

  group('watching', () {
    test('pinned notes come first', () async {
      final plain = await repo.create(title: 'Plain');
      await repo.create(title: 'Pinned', pinned: true);
      // Make sure the order is not by insertion.
      await repo.update(plain, title: 'Plain again');

      final notes = await repo.watchAll().first;

      expect(notes.first.title, 'Pinned');
      expect(notes, hasLength(2));
    });

    test('watchById follows one note', () async {
      final note = await repo.create(title: 'Groceries');

      await repo.togglePinned(note);

      expect((await repo.watchById(note.id).first)!.pinned, isTrue);
    });
  });
}
