import 'dart:convert';

import 'package:test/test.dart';
import 'package:demo_backend/models/note.dart';
import 'package:demo_backend/models/todo.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/change_hub.dart';

void main() {
  late ChangeHub hub;

  setUp(() => hub = ChangeHub());

  /// A connected client of [user], as the `/ws` route registers it.
  List<String> connect([String user = 'alice']) {
    final frames = <String>[];
    hub.add(user, frames.add);
    return frames;
  }

  Map<String, dynamic> decode(String frame) =>
      jsonDecode(frame) as Map<String, dynamic>;

  group('ChangeHub', () {
    test('hello counts the apps of the user who is connecting — this one '
        'too — and nobody else\'s', () {
      expect(decode(hub.helloFrame('alice')), {'type': 'hello', 'clients': 0});

      hub.add('alice', (_) {});
      expect(decode(hub.helloFrame('alice')), {'type': 'hello', 'clients': 1});

      hub
        ..add('alice', (_) {})
        ..add('bob', (_) {});
      expect(decode(hub.helloFrame('alice')), {'type': 'hello', 'clients': 2});
      expect(decode(hub.helloFrame('bob')), {'type': 'hello', 'clients': 1});
      expect(hub.clientCount, 3);
    });

    // App review 2026-09-28 #4: every app heard every user's changes — the
    // kind, the id, the user — and filtered them itself.
    test("a change reaches the apps of the record's user, and only "
        'them', () {
      final alices = connect();
      final bobs = connect('bob');

      hub.recordChanged(
        kind: 'todos',
        id: 'todo-1',
        userId: 'alice',
        at: DateTime.utc(2026, 9, 28),
      );

      expect(alices, hasLength(1));
      expect(bobs, isEmpty);
    });

    test('a change reaches every connected client of its user', () {
      final a = connect();
      final b = connect();

      hub.recordChanged(
        kind: 'todos',
        id: 'todo-1',
        userId: 'alice',
        at: DateTime.utc(2026, 9, 19, 12, 30, 15, 250),
      );

      for (final frames in [a, b]) {
        expect(frames, hasLength(1));
        expect(decode(frames.single), {
          'type': 'changed',
          'kind': 'todos',
          'userId': 'alice',
          'id': 'todo-1',
          'at': '2026-09-19T12:30:15.250Z',
        });
      }
    });

    // QA round 3 (F11's root cause): the app could not tell its own write
    // from another device's, and compared versions to find out.
    test('the frame names the device that wrote the change, when one '
        'said', () {
      final frames = connect();

      hub
        ..recordChanged(
          kind: 'todos',
          id: 'todo-1',
          userId: 'alice',
          at: DateTime.utc(2026, 9, 29),
          device: 'B',
        )
        ..recordChanged(
          kind: 'todos',
          id: 'todo-2',
          userId: 'alice',
          at: DateTime.utc(2026, 9, 29),
        );

      expect(decode(frames[0]), {
        'type': 'changed',
        'kind': 'todos',
        'userId': 'alice',
        'id': 'todo-1',
        'at': '2026-09-29T00:00:00.000Z',
        'device': 'B',
      });
      expect(decode(frames[1]).containsKey('device'), isFalse);
    });

    test('the timestamp is always UTC with a Z', () {
      final frames = connect();

      hub.recordChanged(
        kind: 'notes',
        id: 'note-1',
        userId: 'alice',
        at: DateTime.utc(2026, 9, 19, 12).toLocal(),
      );

      expect(decode(frames.single)['at'], '2026-09-19T12:00:00.000Z');
    });

    test('a removed client hears nothing more', () {
      final frames = <String>[];
      final token = hub.add('alice', frames.add);

      hub
        ..remove(token)
        ..recordChanged(
          kind: 'todos',
          id: 'todo-1',
          userId: 'alice',
          at: DateTime.utc(2026),
        );

      expect(frames, isEmpty);
      expect(hub.clientCount, 0);
      // Removing twice is what a socket that errors and then closes does.
      expect(() => hub.remove(token), returnsNormally);
    });

    test('one dead socket does not stop the others', () {
      final alive = <String>[];
      hub
        ..add('alice', (_) => throw StateError('socket closed'))
        ..add('alice', alive.add);

      hub.recordChanged(
        kind: 'todos',
        id: 'todo-1',
        userId: 'alice',
        at: DateTime.utc(2026),
      );

      expect(alive, hasLength(1));
      // The broken one was dropped, so it is not tried again.
      expect(hub.clientCount, 1);
    });

    // The socket.io round: the live feed's second shape, `/socket_io/`.
    test('every change is told to the feeds it was given besides — whether a '
        '/ws app listens or not — and they count in no hello', () {
      final told = <(String, String, String, String, String?)>[];
      final both = ChangeHub(
        alsoTell: [
          ({
            required String kind,
            required String id,
            required String userId,
            required DateTime at,
            String? device,
          }) => told.add((kind, id, userId, at.toIso8601String(), device)),
        ],
      );

      both
        ..recordChanged(
          kind: 'readings',
          id: 'reading-1',
          userId: 'alice',
          at: DateTime.utc(2026, 10),
          device: 'LAB',
        )
        ..recordChanged(
          kind: 'todos',
          id: 'todo-1',
          userId: 'bob',
          at: DateTime.utc(2026, 10),
        );

      expect(told, [
        ('readings', 'reading-1', 'alice', '2026-10-01T00:00:00.000Z', 'LAB'),
        ('todos', 'todo-1', 'bob', '2026-10-01T00:00:00.000Z', null),
      ]);
      expect(decode(both.helloFrame('alice')), {'type': 'hello', 'clients': 0});
    });
  });

  group('repositories wired to the hub', () {
    test('every write to either kind wakes the clients', () {
      final frames = <String>[];
      hub.add('alice', frames.add);

      final todos = TodoRepository(onChanged: hub.recordChanged);
      final notes = NoteRepository(onChanged: hub.recordChanged);

      todos.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Created',
          updatedAt: DateTime.utc(2026),
        ),
      );
      todos.update(
        'todo-1',
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Edited',
          updatedAt: DateTime.utc(2026, 2),
        ),
        forceUpdate: true,
      );
      todos.delete('todo-1', userId: 'alice', forceDelete: true);
      notes.create(
        Note(
          id: 'note-1',
          userId: 'alice',
          title: 'Created',
          updatedAt: DateTime.utc(2026),
        ),
      );

      expect(frames.map((f) => (decode(f)['kind'], decode(f)['id'])).toList(), [
        ('todos', 'todo-1'),
        ('todos', 'todo-1'),
        ('todos', 'todo-1'),
        ('notes', 'note-1'),
      ]);
    });

    test('the frame names the user whose record changed, and goes to that '
        "user's apps", () {
      final frames = <String>[];
      final bobs = <String>[];
      hub
        ..add('alice', frames.add)
        ..add('bob', bobs.add);
      TodoRepository(onChanged: hub.recordChanged)
        ..create(
          Todo(
            id: 'todo-a',
            userId: 'alice',
            title: 'Hers',
            updatedAt: DateTime.utc(2026),
          ),
        )
        ..create(
          Todo(
            id: 'todo-b',
            userId: 'bob',
            title: 'His',
            updatedAt: DateTime.utc(2026),
          ),
        );

      expect(frames.map((f) => (decode(f)['userId'], decode(f)['id'])), [
        ('alice', 'todo-a'),
      ]);
      expect(bobs.map((f) => (decode(f)['userId'], decode(f)['id'])), [
        ('bob', 'todo-b'),
      ]);
    });

    test("the frame's device is the one the stored version names: the "
        "writer's, or for a tombstone the deleter's", () {
      final frames = <String>[];
      hub.add('alice', frames.add);
      TodoRepository(onChanged: hub.recordChanged)
        ..create(
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Created on A',
            updatedAt: DateTime.utc(2026),
            deviceId: 'A',
          ),
        )
        ..update(
          'todo-1',
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Edited on B',
            updatedAt: DateTime.utc(2026, 2),
            deviceId: 'B',
          ),
          forceUpdate: true,
        )
        ..delete('todo-1', userId: 'alice', forceDelete: true, deviceId: 'C')
        ..create(
          Todo(
            id: 'todo-2',
            userId: 'alice',
            title: 'Nobody said',
            updatedAt: DateTime.utc(2026),
          ),
        );

      expect(
        [for (final frame in frames) decode(frame)['device']],
        ['A', 'B', 'C', null],
      );
    });

    test('a write that changed nothing is not announced', () {
      final frames = <String>[];
      hub.add('alice', frames.add);
      final todos = TodoRepository(onChanged: hub.recordChanged);

      todos.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Created',
          updatedAt: DateTime.utc(2026),
        ),
      );
      frames.clear();

      // A rejected conflict and a delete of something that is not there
      // leave the data alone, so nobody needs to be woken.
      todos.update(
        'todo-1',
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Stale',
          updatedAt: DateTime.utc(2026, 3),
        ),
        baseUpdatedAt: DateTime.utc(2020),
      );
      todos.delete('missing', userId: 'alice');

      expect(frames, isEmpty);
    });

    test('a repository without a hub simply does not announce', () {
      expect(
        () => TodoRepository().create(
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Created',
            updatedAt: DateTime.utc(2026),
          ),
        ),
        returnsNormally,
      );
    });
  });
}
