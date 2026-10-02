import 'package:demo_backend/models/todo.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:test/test.dart';

/// What a write answered is remembered under its key, for its user — and
/// one user's writes do not make the server forget another's (security
/// pass, 2026-10-02: past 1000 keys every user's were cleared at once).
void main() {
  final t0 = DateTime.utc(2026, 10, 2, 12);

  Todo todo(String id, String user, String title) =>
      Todo(id: id, userId: user, title: title, updatedAt: t0);

  test('a thousand writes of bob\'s do not make the server forget the answer '
      'to alice\'s', () {
    final todos = TodoRepository();
    final first = todos.update(
      'alice-1',
      todo('alice-1', 'alice', 'Hers'),
      onlyIfNew: true,
      idempotencyKey: 'alice-key',
    );
    expect(first, isA<OperationSuccess<Todo>>());

    for (var i = 0; i < 1000; i++) {
      todos.update(
        'bob-$i',
        todo('bob-$i', 'bob', 'His'),
        idempotencyKey: 'bob-key-$i',
      );
    }

    // The same request again, as a client sends it when the first answer
    // was lost: the answer it got then, not a conflict with itself.
    final again = todos.update(
      'alice-1',
      todo('alice-1', 'alice', 'Hers'),
      onlyIfNew: true,
      idempotencyKey: 'alice-key',
    );
    expect(again, isA<OperationSuccess<Todo>>());
  });

  test(
    'a user\'s own keys are kept up to the limit, the oldest going first',
    () {
      final todos = TodoRepository();
      for (var i = 0; i <= 1000; i++) {
        todos.update(
          'a-$i',
          todo('a-$i', 'alice', 'Hers'),
          idempotencyKey: 'key-$i',
        );
      }

      expect(
        todos.isIdempotencyKeyProcessed('key-0', userId: 'alice'),
        isFalse,
      );
      expect(todos.isIdempotencyKeyProcessed('key-1', userId: 'alice'), isTrue);
      expect(
        todos.isIdempotencyKeyProcessed('key-1000', userId: 'alice'),
        isTrue,
      );
    },
  );
}
