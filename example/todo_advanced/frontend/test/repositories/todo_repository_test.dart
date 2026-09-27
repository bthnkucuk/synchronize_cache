import 'package:drift/drift.dart' show InvalidDataException, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show UpsertOp;
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/todo_repository.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late TodoRepository repo;

  setUp(() async {
    db = createTestDatabase();
    repo = TodoRepository(db, todoSyncTable(db));
  });

  tearDown(() async {
    await db.close();
  });

  group('TodoRepository', () {
    group('create', () {
      test('creates todo with generated id', () async {
        final todo = await repo.create(title: 'Test Todo');

        expect(todo.id, isNotEmpty);
        expect(todo.title, 'Test Todo');
        expect(todo.completed, false);
        expect(todo.priority, 3);
      });

      test('creates todo with all fields', () async {
        final dueDate = DateTime.utc(2025, 1, 20);

        final todo = await repo.create(
          title: 'Test Todo',
          description: 'Test description',
          completed: true,
          priority: 1,
          dueDate: dueDate,
        );

        expect(todo.title, 'Test Todo');
        expect(todo.description, 'Test description');
        expect(todo.completed, true);
        expect(todo.priority, 1);
        expect(todo.dueDate, dueDate);
      });

      test('enqueues sync operation', () async {
        await repo.create(title: 'Test Todo');

        final outbox = await db.takeOutbox();
        expect(outbox, hasLength(1));
        expect(outbox.first.kind, 'todos');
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

    group('getAll', () {
      test('returns empty list when no todos', () async {
        final todos = await repo.getAll();
        expect(todos, isEmpty);
      });

      test('returns all non-deleted todos', () async {
        await repo.create(title: 'Todo 1');
        await repo.create(title: 'Todo 2');

        final todos = await repo.getAll();
        expect(todos, hasLength(2));
      });

      test('excludes soft-deleted todos', () async {
        final todo = await repo.create(title: 'Test Todo');
        await repo.delete(todo);

        final todos = await repo.getAll();
        expect(todos, isEmpty);
      });
    });

    group('getById', () {
      test('returns todo when exists', () async {
        final created = await repo.create(title: 'Test Todo');

        final found = await repo.getById(created.id);
        expect(found, isNotNull);
        expect(found!.id, created.id);
      });

      test('returns null when not exists', () async {
        final found = await repo.getById('non-existent');
        expect(found, isNull);
      });
    });

    group('watchAll', () {
      test('emits updates when todos change', () async {
        // Clear initial outbox
        final initialOutbox = await db.takeOutbox();
        await db.ackOutbox(initialOutbox.map((o) => o.opId));

        // Wait for stream to be ready
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final stream = repo.watchAll();
        final results = <List<Todo>>[];

        final subscription = stream.listen(results.add);

        // Create a todo
        await repo.create(title: 'Test Todo');

        // Wait for stream update
        await Future<void>.delayed(const Duration(milliseconds: 100));

        await subscription.cancel();

        expect(results.length, greaterThanOrEqualTo(1));
        expect(results.last, hasLength(1));
      });
    });

    group('update', () {
      test('updates todo fields', () async {
        final todo = await repo.create(title: 'Original');

        final updated = await repo.update(
          todo,
          title: 'Updated',
          completed: true,
        );

        expect(updated.title, 'Updated');
        expect(updated.completed, true);
      });

      test('tracks changed fields', () async {
        final todo = await repo.create(title: 'Original');

        // Clear create operation
        final initialOutbox = await db.takeOutbox();
        await db.ackOutbox(initialOutbox.map((o) => o.opId));

        await repo.update(todo, title: 'Updated');

        final outbox = await db.takeOutbox();
        expect(outbox, hasLength(1));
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

      test('an edit that changes nothing queues nothing', () async {
        final todo = await repo.create(title: 'Same');
        await db.ackOutbox([for (final op in await db.takeOutbox()) op.opId]);

        await repo.update(todo, title: 'Same', description: const Value(null));

        expect(await db.takeOutbox(), isEmpty);
      });
    });

    // Two windows of the app on one device share one database, and each
    // form holds the row as it was when it opened. A save must not put back
    // what another window changed meanwhile.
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

        // The create, then one edit per window, each naming only its own
        // field — and the second carries the first one's title.
        final ops = (await db.takeOutbox()).cast<UpsertOp>();
        expect(
          [for (final op in ops) op.changedFields],
          [
            null,
            {'title'},
            {'description'},
          ],
        );
        expect(ops.last.payloadJson['title'], 'T1-title');
      });

      test('two windows editing the same field: the later save wins', () async {
        final todo = await repo.create(title: 'Zebra');
        final window1 = (await repo.getById(todo.id))!;
        final window2 = (await repo.getById(todo.id))!;

        await save(window1, title: 'Zebra renamed in window 1');
        await save(window2, title: 'Zebra renamed in window 2');

        expect(
          (await repo.getById(todo.id))!.title,
          'Zebra renamed in window 2',
        );
      });

      test('an edit of a todo deleted meanwhile is refused, and queues '
          'nothing', () async {
        final todo = await repo.create(title: 'Doomed');
        final shown = (await repo.getById(todo.id))!;
        await repo.delete(shown);
        final queued = (await db.takeOutbox()).length;

        await expectLater(save(shown, title: 'Too late'), throwsStateError);

        expect(await db.takeOutbox(), hasLength(queued));
        expect((await repo.getById(todo.id))!.deletedAtLocal, isNotNull);
      });
    });

    group('toggleCompleted', () {
      // Toggling is not an edit of the description or the due date: named
      // as changed, they would win a conflict with the old values over
      // whatever another device wrote into them.
      test('changes completed and nothing else', () async {
        final dueDate = DateTime.utc(2026, 10, 1);
        final todo = await repo.create(
          title: 'Call Ann',
          description: 'About the lease',
          dueDate: dueDate,
        );
        await db.ackOutbox([for (final op in await db.takeOutbox()) op.opId]);

        final toggled = await repo.toggleCompleted(todo);

        expect(toggled.completed, isTrue);
        expect(toggled.description, 'About the lease');
        expect(toggled.dueDate!.isAtSameMomentAs(dueDate), isTrue);
        final op = (await db.takeOutbox()).single as UpsertOp;
        expect(op.changedFields, {'completed'});
      });

      test('toggles from false to true', () async {
        final todo = await repo.create(title: 'Test', completed: false);

        final toggled = await repo.toggleCompleted(todo);
        expect(toggled.completed, true);
      });

      test('toggles from true to false', () async {
        final todo = await repo.create(title: 'Test', completed: true);

        final toggled = await repo.toggleCompleted(todo);
        expect(toggled.completed, false);
      });
    });

    group('delete', () {
      test('soft deletes todo locally', () async {
        final todo = await repo.create(title: 'Test Todo');

        await repo.delete(todo);

        final found = await repo.getById(todo.id);
        expect(found!.deletedAtLocal, isNotNull);
      });

      test('todo not visible in getAll after delete', () async {
        final todo = await repo.create(title: 'Test Todo');

        await repo.delete(todo);

        final todos = await repo.getAll();
        expect(todos, isEmpty);
      });

      test('enqueues delete operation', () async {
        final todo = await repo.create(title: 'Test Todo');

        // Clear create operation
        final initialOutbox = await db.takeOutbox();
        await db.ackOutbox(initialOutbox.map((o) => o.opId));

        await repo.delete(todo);

        final outbox = await db.takeOutbox();
        expect(outbox, hasLength(1));
      });
    });

    group('upsertFromServer', () {
      test('inserts new todo', () async {
        final now = DateTime.now().toUtc();
        final todo = Todo(
          id: 'server-id',
          title: 'Server Todo',
          updatedAt: now,
        );

        await repo.upsertFromServer(todo);

        final found = await repo.getById('server-id');
        expect(found, isNotNull);
        expect(found!.title, 'Server Todo');
      });

      test('updates existing todo', () async {
        final now = DateTime.now().toUtc();
        final todo = await repo.create(title: 'Original');

        final serverTodo = Todo(
          id: todo.id,
          title: 'Updated from Server',
          updatedAt: now,
        );

        await repo.upsertFromServer(serverTodo);

        final found = await repo.getById(todo.id);
        expect(found!.title, 'Updated from Server');
      });

      test('does not enqueue sync operation', () async {
        final now = DateTime.now().toUtc();

        // Clear any existing operations
        final initialOutbox = await db.takeOutbox();
        await db.ackOutbox(initialOutbox.map((o) => o.opId));

        final todo = Todo(
          id: 'server-id',
          title: 'Server Todo',
          updatedAt: now,
        );

        await repo.upsertFromServer(todo);

        final outbox = await db.takeOutbox();
        expect(outbox, isEmpty);
      });
    });

    group('hardDeleteFromServer', () {
      test('removes todo completely', () async {
        final todo = await repo.create(title: 'Test Todo');

        await repo.hardDeleteFromServer(todo.id);

        final found = await repo.getById(todo.id);
        expect(found, isNull);
      });
    });

    group('getDeletedIds', () {
      test('returns ids of deleted todos', () async {
        final todo1 = await repo.create(title: 'Todo 1');
        await repo.create(title: 'Todo 2');

        await repo.delete(todo1);

        final deletedIds = await repo.getDeletedIds();
        expect(deletedIds, contains(todo1.id));
        expect(deletedIds, hasLength(1));
      });
    });

    group('cleanupDeleted', () {
      test('removes all soft-deleted todos', () async {
        final todo1 = await repo.create(title: 'Todo 1');
        final todo2 = await repo.create(title: 'Todo 2');

        await repo.delete(todo1);
        await repo.delete(todo2);

        final deleted = await repo.cleanupDeleted();
        expect(deleted, 2);

        final found1 = await repo.getById(todo1.id);
        final found2 = await repo.getById(todo2.id);
        expect(found1, isNull);
        expect(found2, isNull);
      });
    });
  });
}
