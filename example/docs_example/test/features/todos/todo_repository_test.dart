import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart' show InvalidDataException, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show DeleteOp, UpsertOp;

import '../../helpers/test_database.dart';

/// The todos of one user: every change is written here first and queued in
/// the same transaction, naming exactly the fields that changed.
void main() {
  late AppDatabase db;
  late TodoRepository repo;

  setUp(() {
    db = createTestDatabase();
    repo = TodoRepository(db, todoSyncTable(db), userId: 'alice');
  });

  tearDown(() => db.close());

  /// Takes everything queued so far out of the way.
  Future<void> ackAll() async =>
      db.outbox.ack([for (final op in await db.outbox.take()) op.opId]);

  group('create', () {
    test('a new todo has a generated id and the defaults', () async {
      final todo = await repo.create(title: 'Test Todo');

      expect(todo.id, isNotEmpty);
      expect(todo.title, 'Test Todo');
      expect(todo.completed, isFalse);
      expect(todo.priority, 3);
      expect(todo.userId, 'alice');
    });

    test(
      'keeps every field it is given, and the priority within 1–5',
      () async {
        final dueDate = DateTime.utc(2025, 1, 20);

        final todo = await repo.create(
          title: 'Test Todo',
          description: 'Test description',
          completed: true,
          priority: 9,
          dueDate: dueDate,
        );

        expect(todo.description, 'Test description');
        expect(todo.completed, isTrue);
        expect(todo.priority, 5);
        expect((await repo.getById(todo.id))!.dueDate, dueDate);
      },
    );

    test('queues a create the server has never seen', () async {
      await repo.create(title: 'Test Todo');

      final outbox = await db.outbox.take();
      expect(outbox, hasLength(1));
      final op = outbox.single as UpsertOp;
      expect(op.kind, 'todos');
      expect(op.baseUpdatedAt, isNull);
    });

    // The form and the backend stop at `Todo.maxTitleLength`; it has to be
    // exactly what the table stores, or one of them lets a title through
    // that this device cannot keep.
    test('stores a title of Todo.maxTitleLength characters and not one '
        'more', () async {
      final longest = await repo.create(title: 'x' * Todo.maxTitleLength);
      expect((await repo.getById(longest.id))!.title, hasLength(255));

      await expectLater(
        repo.create(title: 'x' * (Todo.maxTitleLength + 1)),
        throwsA(isA<InvalidDataException>()),
      );
    });
  });

  group('reading', () {
    test('getAll leaves out the deleted, most urgent first', () async {
      await repo.create(title: 'Later', priority: 4);
      await repo.create(title: 'Now', priority: 1);
      final gone = await repo.create(title: 'Gone');
      await repo.delete(gone);

      expect(
        [for (final todo in await repo.getAll()) todo.title],
        ['Now', 'Later'],
      );
    });

    test('getById finds a todo, and nothing for an unknown id', () async {
      final created = await repo.create(title: 'Test Todo');

      expect((await repo.getById(created.id))!.id, created.id);
      expect(await repo.getById('non-existent'), isNull);
    });

    test('watchAll follows the writes', () async {
      final seen = <List<Todo>>[];
      final subscription = repo.watchAll().listen(seen.add);
      addTearDown(subscription.cancel);

      await repo.create(title: 'Test Todo');
      await pumpEventQueue();

      expect(seen.last, hasLength(1));
    });

    test('watchById follows one todo, deleted or not', () async {
      final todo = await repo.create(title: 'Water the plants');
      final seen = <Todo?>[];
      final subscription = repo.watchById(todo.id).listen(seen.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      await repo.update(todo, title: 'Water the ferns');
      await pumpEventQueue();

      expect(seen.last!.title, 'Water the ferns');
      expect(await repo.watchById('non-existent').first, isNull);
    });
  });

  group('update', () {
    test('changes the fields given, and queues exactly those', () async {
      final todo = await repo.create(title: 'Original');
      await ackAll();

      final updated = await repo.update(
        todo,
        title: 'Updated',
        completed: true,
      );

      expect(updated.title, 'Updated');
      expect(updated.completed, isTrue);
      final op = (await db.outbox.take()).single as UpsertOp;
      expect(op.changedFields, {'title', 'completed'});
      expect(op.baseUpdatedAt, todo.updatedAt);
    });

    test('Value(null) clears the description; leaving it out keeps '
        'it', () async {
      final todo = await repo.create(title: 'Call Ann', description: 'Why');

      final kept = await repo.update(todo, title: 'Call Ann back');
      expect(kept.description, 'Why');

      final cleared = await repo.update(kept, description: const Value(null));
      expect(cleared.description, isNull);
      expect((await repo.getById(todo.id))!.description, isNull);
    });

    test('the due date is named due_date, as in the payload', () async {
      final todo = await repo.create(title: 'Pay the bill');
      await ackAll();

      await repo.update(todo, dueDate: Value(DateTime.utc(2026, 10)));

      final op = (await db.outbox.take()).single as UpsertOp;
      expect(op.changedFields, {'due_date'});
    });

    test('an edit that changes nothing queues nothing', () async {
      final todo = await repo.create(title: 'Same');
      await ackAll();

      await repo.update(todo, title: 'Same', description: const Value(null));

      expect(await db.outbox.take(), isEmpty);
    });
  });

  // Two windows of the app on one device share one database, and each form
  // holds the row as it was when it opened. A save must not put back what
  // another window changed meanwhile.
  group('update from a row that is no longer current', () {
    /// What a form sends: every field it shows, the edited one among them.
    Future<Todo> save(Todo shown, {String? title, String? description}) =>
        repo.update(
          shown,
          title: title ?? shown.title,
          description: Value(description ?? shown.description),
          completed: shown.completed,
          priority: shown.priority,
          dueDate: Value(shown.dueDate),
        );

    test('two windows editing different fields keep both edits', () async {
      final todo = await repo.create(title: 'Offline todo 1');
      final window1 = (await repo.getById(todo.id))!;
      final window2 = (await repo.getById(todo.id))!;

      await save(window1, title: 'T1-title');
      await save(window2, description: 'T2-desc');

      final row = (await repo.getById(todo.id))!;
      expect(row.title, 'T1-title');
      expect(row.description, 'T2-desc');

      // Nothing was sent in between: both edits are folded into the create
      // that waits in the outbox — one operation, one request, with both
      // fields (the writer coalesces the edits of a row no push has taken).
      final ops = (await db.outbox.take()).cast<UpsertOp>();
      expect(ops, hasLength(1));
      expect(ops.single.changedFields, isNull, reason: 'still a creation');
      expect(ops.single.payloadJson['title'], 'T1-title');
      expect(ops.single.payloadJson['description'], 'T2-desc');
    });

    test('two windows editing the same field: the later save wins', () async {
      final todo = await repo.create(title: 'Zebra');
      final window1 = (await repo.getById(todo.id))!;
      final window2 = (await repo.getById(todo.id))!;

      await save(window1, title: 'Zebra renamed in window 1');
      await save(window2, title: 'Zebra renamed in window 2');

      expect((await repo.getById(todo.id))!.title, 'Zebra renamed in window 2');
    });

    test('an edit of a todo deleted meanwhile is refused, and queues '
        'nothing', () async {
      final todo = await repo.create(title: 'Doomed');
      final shown = (await repo.getById(todo.id))!;
      await repo.delete(shown);
      final queued = (await db.outbox.take()).length;

      await expectLater(save(shown, title: 'Too late'), throwsStateError);

      expect(await db.outbox.take(), hasLength(queued));
      expect((await repo.getById(todo.id))!.deletedAtLocal, isNotNull);
    });
  });

  group('toggleCompleted', () {
    // Toggling is not an edit of the description or the due date: named as
    // changed, they would win a conflict with the old values over whatever
    // another device wrote into them.
    test('changes completed and nothing else', () async {
      final dueDate = DateTime.utc(2026, 10, 1);
      final todo = await repo.create(
        title: 'Call Ann',
        description: 'About the lease',
        dueDate: dueDate,
      );
      await ackAll();

      final toggled = await repo.toggleCompleted(todo);

      expect(toggled.completed, isTrue);
      expect(toggled.description, 'About the lease');
      expect(toggled.dueDate!.isAtSameMomentAs(dueDate), isTrue);
      final op = (await db.outbox.take()).single as UpsertOp;
      expect(op.changedFields, {'completed'});
    });

    test('flips both ways', () async {
      final open = await repo.create(title: 'Open');
      final done = await repo.create(title: 'Done', completed: true);

      expect((await repo.toggleCompleted(open)).completed, isTrue);
      expect((await repo.toggleCompleted(done)).completed, isFalse);
    });
  });

  group('delete', () {
    test('soft-deletes here and queues the delete against the version '
        'shown', () async {
      final todo = await repo.create(title: 'Test Todo');
      await ackAll();

      await repo.delete(todo);

      final row = await repo.getById(todo.id);
      expect(row, isNotNull, reason: 'the row stays until the server agrees');
      expect(row!.deletedAtLocal, isNotNull);
      // The version moves forward too: what is derived from the table — the
      // search index — only notices a row whose version moved.
      expect(row.updatedAt.isAfter(todo.updatedAt), isTrue);
      expect(await repo.getAll(), isEmpty);
      final op = (await db.outbox.take()).single as DeleteOp;
      expect(op.baseUpdatedAt, todo.updatedAt);
    });

    test('getDeletedIds names the soft-deleted, cleanupDeleted removes '
        'them', () async {
      final gone = await repo.create(title: 'Todo 1');
      final kept = await repo.create(title: 'Todo 2');
      await repo.delete(gone);

      expect(await repo.getDeletedIds(), [gone.id]);
      expect(await repo.cleanupDeleted(), 1);
      expect(await repo.getById(gone.id), isNull);
      expect(await repo.getById(kept.id), isNotNull);
    });
  });

  group('what a pull writes', () {
    test(
      'upsertFromServer writes the server\'s row and queues nothing',
      () async {
        final todo = await repo.create(title: 'Original');
        await ackAll();

        await repo.upsertFromServer(
          Todo(
            id: todo.id,
            title: 'Updated from Server',
            updatedAt: DateTime.utc(2026),
          ),
        );
        await repo.upsertFromServer(
          Todo(
            id: 'server-id',
            title: 'Server Todo',
            updatedAt: DateTime.utc(2026),
          ),
        );

        expect((await repo.getById(todo.id))!.title, 'Updated from Server');
        expect((await repo.getById('server-id'))!.title, 'Server Todo');
        expect(await db.outbox.take(), isEmpty);
      },
    );

    test('hardDeleteFromServer removes the row for good', () async {
      final todo = await repo.create(title: 'Test Todo');

      await repo.hardDeleteFromServer(todo.id);

      expect(await repo.getById(todo.id), isNull);
    });
  });
}
