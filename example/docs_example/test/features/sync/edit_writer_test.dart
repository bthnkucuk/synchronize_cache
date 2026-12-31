import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/data/edit_writer.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show UpsertOp;

import '../../helpers/test_database.dart';

/// An edit laid over a row as it is when it is written, with the writer's
/// transaction the only one — what the repositories' `update` is made of.
void main() {
  late AppDatabase db;
  late TodoRepository todos;
  late EditWriter<Todo> edits;

  setUp(() {
    db = createTestDatabase();
    todos = TodoRepository(db, todoSyncTable(db), userId: 'alice');
    edits = EditWriter<Todo>(db, todoSyncTable(db));
  });

  tearDown(() => db.close());

  Future<void> ackAll() async =>
      db.outbox.ack([for (final op in await db.outbox.take()) op.opId]);

  test('a row that changes between the read and the write gets the edit '
      'laid over its new version, based on that version', () async {
    final todo = await todos.create(title: 'Buy milk');
    await ackAll();
    final pulledAt = DateTime.utc(2026, 9, 28, 12);
    var reads = 0;

    final written = await edits.write(
      read: () async {
        final row = (await todos.getById(todo.id))!;
        // Right after the first read, a pull stores the server's version.
        if (++reads == 1) {
          await todos.upsertFromServer(
            row.copyWith(
              description: const Value('From the server'),
              updatedAt: pulledAt,
            ),
          );
        }
        return row;
      },
      changedFields: {'completed'},
      edit: (current, now) => current.copyWith(completed: true, updatedAt: now),
    );

    final row = (await todos.getById(todo.id))!;
    expect(row, written);
    expect(row.completed, isTrue);
    expect(row.description, 'From the server', reason: 'the pull is kept');
    final op = (await db.outbox.take()).single as UpsertOp;
    expect(op.changedFields, {'completed'});
    expect(op.baseUpdatedAt, pulledAt);
    expect(op.payloadJson['description'], 'From the server');
    // Read, read again inside the write (moved), read, read inside the write.
    expect(reads, 4);
  });

  test('a row deleted between the read and the write is not written, and '
      'nothing is queued', () async {
    final todo = await todos.create(title: 'Doomed');
    await ackAll();
    var reads = 0;

    await expectLater(
      edits.write(
        read: () async {
          final row = (await todos.getById(todo.id))!;
          if (row.deletedAtLocal != null) throw StateError('deleted');
          if (++reads == 1) await todos.delete(row);
          return row;
        },
        changedFields: {'title'},
        edit: (current, now) => current.copyWith(title: 'Late', updatedAt: now),
      ),
      throwsStateError,
    );

    final queued = await db.outbox.take();
    expect(queued, hasLength(1), reason: 'the delete, and nothing else');
    expect((await todos.getById(todo.id))!.title, 'Doomed');
  });

  test('a row that never stops changing is given up on', () async {
    final todo = await todos.create(title: 'Busy');
    var version = 0;

    await expectLater(
      edits.write(
        read: () async {
          final row = (await todos.getById(todo.id))!;
          await todos.upsertFromServer(
            row.copyWith(
              updatedAt: DateTime.utc(2026).add(Duration(seconds: ++version)),
            ),
          );
          return row;
        },
        changedFields: {'title'},
        edit: (current, now) => current.copyWith(title: 'Mine', updatedAt: now),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'todos/${todo.id} kept changing while it was edited',
        ),
      ),
    );
    expect((await todos.getById(todo.id))!.title, 'Busy');
  });
}
