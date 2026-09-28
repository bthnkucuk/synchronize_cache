import 'package:docs_example/features/todos/model/todo.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

/// A todo as a value: what it holds, how it travels, and what a copy keeps.
void main() {
  final now = DateTime.utc(2025, 1, 15, 10, 30);

  test('a todo has its defaults', () {
    final todo = Todo(id: 'test-id', title: 'Test Todo', updatedAt: now);

    expect(todo.id, 'test-id');
    expect(todo.title, 'Test Todo');
    expect(todo.description, isNull);
    expect(todo.completed, isFalse);
    expect(todo.priority, 3);
    expect(todo.dueDate, isNull);
    expect(todo.updatedAt, now);
    expect(todo.deletedAt, isNull);
    expect(todo.deletedAtLocal, isNull);
  });

  group('JSON', () {
    test('parses the minimal record the server sends', () {
      final todo = Todo.fromJson({
        'id': 'test-id',
        'title': 'Test Todo',
        'completed': false,
        'priority': 3,
        'updated_at': now.toIso8601String(),
      });

      expect(todo.id, 'test-id');
      expect(todo.title, 'Test Todo');
      expect(todo.completed, isFalse);
      expect(todo.priority, 3);
      expect(todo.updatedAt, now);
      expect(todo.description, isNull);
      expect(todo.dueDate, isNull);
      expect(todo.deletedAt, isNull);
    });

    test('parses the full record, snake_case', () {
      final dueDate = DateTime.utc(2025, 1, 20);
      final deletedAt = DateTime.utc(2025, 1, 16);

      final todo = Todo.fromJson({
        'id': 'test-id',
        'user_id': 'alice',
        'title': 'Test Todo',
        'description': 'Test description',
        'completed': true,
        'priority': 1,
        'due_date': dueDate.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'deleted_at': deletedAt.toIso8601String(),
        'deleted_at_local': deletedAt.toIso8601String(),
      });

      expect(todo.userId, 'alice');
      expect(todo.description, 'Test description');
      expect(todo.completed, isTrue);
      expect(todo.priority, 1);
      expect(todo.dueDate, dueDate);
      expect(todo.deletedAt, deletedAt);
      expect(todo.deletedAtLocal, deletedAt);
    });

    test('names every field, the empty ones as null', () {
      final json = Todo(
        id: 'test-id',
        title: 'Test Todo',
        updatedAt: now,
      ).toJson();

      expect(json, {
        'id': 'test-id',
        'user_id': null,
        'device_id': null,
        'title': 'Test Todo',
        'description': null,
        'completed': false,
        'priority': 3,
        'due_date': null,
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
        'deleted_at_local': null,
      });
    });

    test('a round trip keeps everything', () {
      final original = Todo(
        id: 'test-id',
        userId: 'alice',
        title: 'Test Todo',
        description: 'Test description',
        completed: true,
        priority: 2,
        dueDate: DateTime.utc(2025, 1, 20),
        updatedAt: now,
        deletedAt: DateTime.utc(2025, 1, 16),
        deletedAtLocal: DateTime.utc(2025, 1, 16),
      );

      expect(Todo.fromJson(original.toJson()), original);
    });
  });

  group('copyWith', () {
    final full = Todo(
      id: 'test-id',
      title: 'Call Ann',
      description: 'About the lease',
      dueDate: DateTime.utc(2025, 2),
      updatedAt: now,
    );

    test('without arguments is an equal todo', () {
      expect(full.copyWith(), full);
    });

    test('changes what it is given', () {
      final copy = full.copyWith(title: 'Call Ann back', completed: true);

      expect(copy.title, 'Call Ann back');
      expect(copy.completed, isTrue);
      expect(copy.description, 'About the lease');
      expect(copy.updatedAt, now);
    });

    test('Value(null) clears a nullable field; leaving it out keeps it', () {
      final cleared = full.copyWith(
        description: const Value(null),
        dueDate: const Value(null),
      );

      expect(cleared.description, isNull);
      expect(cleared.dueDate, isNull);
      expect(full.copyWith(priority: 1).description, 'About the lease');
      expect(full.copyWith(priority: 1).dueDate, DateTime.utc(2025, 2));
    });
  });

  test('toString says which todo', () {
    expect(
      Todo(id: 'test-id', title: 'Test Todo', updatedAt: now).toString(),
      'Todo(id: test-id, title: Test Todo, completed: false)',
    );
  });

  test('equal todos are equal, with equal hash codes', () {
    Todo todo({String title = 'Test Todo'}) => Todo(
      id: 'test-id',
      title: title,
      description: 'Description',
      completed: true,
      priority: 2,
      dueDate: DateTime.utc(2025, 1, 20),
      updatedAt: now,
    );

    expect(todo(), todo());
    expect(todo().hashCode, todo().hashCode);
    expect(todo(title: 'Another'), isNot(todo()));
  });
}
