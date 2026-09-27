import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';
import 'package:todo_advanced_backend/models/note.dart';
import 'package:todo_advanced_backend/models/todo.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

import '../../routes/attachments/[id].dart' as attachments_id;
import '../../routes/notes/[id].dart' as notes_id;
import '../../routes/simulate/attach.dart' as simulate_attach;
import '../../routes/simulate/complete.dart' as simulate_complete;
import '../../routes/simulate/prioritize.dart' as simulate_prioritize;
import '../../routes/todos/[id].dart' as todos_id;
import '../../routes/todos/index.dart' as todos_index;

class _MockRequestContext extends Mock implements RequestContext {}

/// Every record belongs to one user, and nobody else can tell it exists.
///
/// Alice and bob share the server. Each test is a request made with one of
/// their tokens — `as(user)` sets who the middleware says the caller is —
/// against the real route handlers and repositories.
void main() {
  late TodoRepository todos;
  late NoteRepository notes;
  late AttachmentStore attachments;
  late UserDirectory users;
  late _MockRequestContext context;
  late String caller;

  final t0 = DateTime.utc(2026, 9, 27, 12);

  Todo todo(String id, String user, {int second = 0, DateTime? due}) => Todo(
    id: id,
    userId: user,
    title: 'Todo $id',
    dueDate: due,
    updatedAt: t0.add(Duration(seconds: second)),
  );

  setUp(() {
    todos = TodoRepository();
    notes = NoteRepository();
    attachments = AttachmentStore();
    users = UserDirectory();
    context = _MockRequestContext();
    caller = 'alice';
    when(() => context.read<TodoRepository>()).thenReturn(todos);
    when(() => context.read<NoteRepository>()).thenReturn(notes);
    when(() => context.read<AttachmentStore>()).thenReturn(attachments);
    when(() => context.read<UserDirectory>()).thenReturn(users);
    when(() => context.read<SimulationService>())
        .thenReturn(SimulationService(todos, notes, attachments));
    when(() => context.read<AuthenticatedUser>())
        .thenAnswer((_) => AuthenticatedUser(caller));

    todos
      ..create(todo('alice-1', 'alice'))
      ..create(todo('bob-1', 'bob', second: 1));
    notes.create(
      Note(id: 'bob-note', userId: 'bob', title: 'His', updatedAt: t0),
    );
  });

  void as(String user, Request request) {
    caller = user;
    when(() => context.request).thenReturn(request);
  }

  Future<Map<String, dynamic>> json(Response response) async =>
      jsonDecode(await response.body()) as Map<String, dynamic>;

  /// Every id a pull as [user] returns, following the page tokens.
  Future<List<List<String>>> pullPages(String user, {int limit = 2}) async {
    final pages = <List<String>>[];
    String? token;
    do {
      as(
        user,
        Request.get(
          Uri.parse(
            'http://localhost/todos?limit=$limit'
            '${token == null ? '' : '&pageToken=$token'}',
          ),
        ),
      );
      final body = await json(await todos_index.onRequest(context));
      pages.add([
        for (final item in body['items'] as List) item['id'] as String,
      ]);
      token = body['nextPageToken'] as String?;
    } while (token != null && pages.length < 20);
    return pages;
  }

  group('the sync API', () {
    test('a pull returns the caller\'s records, stamped as theirs, and '
        'nobody else\'s', () async {
      as('alice', Request.get(Uri.parse('http://localhost/todos')));

      final items =
          (await json(await todos_index.onRequest(context)))['items'] as List;

      expect([for (final item in items) item['id']], ['alice-1']);
      expect(items.single['user_id'], 'alice');
    });

    test(
      'alice cannot fetch bob\'s todo: 404, as if it did not exist',
      () async {
        as('alice', Request.get(Uri.parse('http://localhost/todos/bob-1')));

        final response = await todos_id.onRequest(context, 'bob-1');

        expect(response.statusCode, HttpStatus.notFound);
        expect((await json(response))['error'], 'Todo not found');
      },
    );

    test('alice cannot edit bob\'s todo, not even by force', () async {
      final before = todos.get('bob-1')!;
      as(
        'alice',
        Request.put(
          Uri.parse('http://localhost/todos/bob-1'),
          headers: {'x-force-update': 'true'},
          body: jsonEncode({'title': 'Hers now'}),
        ),
      );

      final response = await todos_id.onRequest(context, 'bob-1');

      expect(response.statusCode, HttpStatus.notFound);
      final after = todos.get('bob-1')!;
      expect(after.title, before.title);
      expect(after.userId, 'bob');
      expect(after.updatedAt, before.updatedAt);
    });

    test('alice cannot delete bob\'s todo, not even by force', () async {
      as(
        'alice',
        Request.delete(
          Uri.parse('http://localhost/todos/bob-1'),
          headers: {'x-force-delete': 'true'},
        ),
      );

      final response = await todos_id.onRequest(context, 'bob-1');

      expect(response.statusCode, HttpStatus.notFound);
      expect(todos.get('bob-1')!.deletedAt, isNull);
    });

    test('alice cannot create a record over bob\'s id', () async {
      as(
        'alice',
        Request.post(
          Uri.parse('http://localhost/todos'),
          body: jsonEncode({'id': 'bob-1', 'title': 'Mine'}),
        ),
      );

      final response = await todos_index.onRequest(context);

      expect(response.statusCode, HttpStatus.notFound);
      expect(todos.get('bob-1')!.userId, 'bob');
    });

    test('a write is stored as the caller\'s, whatever user_id the body '
        'names', () async {
      as(
        'alice',
        Request.put(
          Uri.parse('http://localhost/todos/new-1'),
          body: jsonEncode({'title': 'Written by alice', 'user_id': 'bob'}),
        ),
      );

      final response = await todos_id.onRequest(context, 'new-1');

      expect(response.statusCode, HttpStatus.ok);
      expect((await json(response))['user_id'], 'alice');
      expect(todos.get('new-1')!.userId, 'alice');
      expect(await pullPages('bob'), [
        ['bob-1'],
      ]);
    });

    test('a note of another user is not found either', () async {
      as('alice', Request.get(Uri.parse('http://localhost/notes/bob-note')));
      expect(
        (await notes_id.onRequest(context, 'bob-note')).statusCode,
        HttpStatus.notFound,
      );

      as(
        'alice',
        Request.put(
          Uri.parse('http://localhost/notes/bob-note'),
          body: jsonEncode({'title': 'Hers now'}),
        ),
      );
      expect(
        (await notes_id.onRequest(context, 'bob-note')).statusCode,
        HttpStatus.notFound,
      );

      as('alice', Request.delete(Uri.parse('http://localhost/notes/bob-note')));
      expect(
        (await notes_id.onRequest(context, 'bob-note')).statusCode,
        HttpStatus.notFound,
      );
      expect(notes.get('bob-note')!.title, 'His');
      expect(notes.get('bob-note')!.deletedAt, isNull);
    });

    test('an idempotency key is the caller\'s own: the same key from '
        'another user is another request', () async {
      Request put(String id) => Request.put(
        Uri.parse('http://localhost/todos/$id'),
        headers: {'x-idempotency-key': 'same-key'},
        body: jsonEncode({'title': 'Sent with the same key'}),
      );

      as('alice', put('alice-2'));
      expect((await todos_id.onRequest(context, 'alice-2')).statusCode, 200);
      as('bob', put('bob-2'));
      expect((await todos_id.onRequest(context, 'bob-2')).statusCode, 200);

      expect(todos.get('bob-2')?.userId, 'bob');
    });
  });

  group('pull pages', () {
    setUp(() {
      // Interleaved in time, with ties, so neither user's page boundaries
      // can come from the other's rows.
      todos
        ..create(todo('alice-2', 'alice', second: 1))
        ..create(todo('alice-3', 'alice', second: 3))
        ..create(todo('bob-2', 'bob', second: 3))
        ..create(todo('alice-4', 'alice', second: 3))
        ..create(todo('bob-3', 'bob', second: 4))
        ..create(todo('alice-5', 'alice', second: 5));
    });

    test('are keyset pages over the caller\'s own rows: in (updated_at, id) '
        'order, each token one of theirs, nothing twice, nothing '
        'skipped', () async {
      final pages = await pullPages('alice');

      expect(pages, [
        ['alice-1', 'alice-2'],
        ['alice-3', 'alice-4'],
        ['alice-5'],
      ]);
      expect(await pullPages('bob'), [
        ['bob-1', 'bob-2'],
        ['bob-3'],
      ]);
    });

    test('a page token naming another user\'s row reveals nothing and skips '
        'nothing: the pull starts over at the caller\'s first row', () async {
      as(
        'alice',
        Request.get(
          Uri.parse('http://localhost/todos?limit=2&pageToken=bob-2'),
        ),
      );

      final body = await json(await todos_index.onRequest(context));

      expect(
        [for (final item in body['items'] as List) item['id']],
        ['alice-1', 'alice-2'],
      );
      expect(body['nextPageToken'], 'alice-2');
    });

    test('updatedSince narrows the caller\'s rows, not the others\'', () async {
      as(
        'alice',
        Request.get(
          Uri.parse(
            'http://localhost/todos?updatedSince='
            '${Uri.encodeQueryComponent(t0.add(const Duration(seconds: 2)).toIso8601String())}',
          ),
        ),
      );

      final body = await json(await todos_index.onRequest(context));

      expect(
        [for (final item in body['items'] as List) item['id']],
        ['alice-3', 'alice-4', 'alice-5'],
      );
    });
  });

  group('attachments', () {
    setUp(() => attachments.put('bob-note', 'His transcript.'));

    test('alice cannot download bob\'s: 404, like one that does not '
        'exist', () async {
      as(
        'alice',
        Request.get(Uri.parse('http://localhost/attachments/bob-note')),
      );

      final response = attachments_id.onRequest(context, 'bob-note');

      expect(response.statusCode, HttpStatus.notFound);
      expect((await json(response))['error'], 'Attachment not found');
    });

    test('bob can', () async {
      as(
        'bob',
        Request.get(Uri.parse('http://localhost/attachments/bob-note')),
      );

      final response = attachments_id.onRequest(context, 'bob-note');

      expect(response.statusCode, HttpStatus.ok);
      expect(await response.body(), 'His transcript.');
    });
  });

  group('the test hooks, told whose record it is', () {
    Future<Response> attach(Map<String, Object?> body) {
      as(
        'nobody',
        Request.post(
          Uri.parse('http://localhost/simulate/attach'),
          body: jsonEncode(body),
        ),
      );
      return simulate_attach.onRequest(context);
    }

    test('alice cannot attach anything to bob\'s note', () async {
      final response = await attach({
        'id': 'bob-note',
        'text': 'Written for alice',
        'user': 'alice',
      });

      expect(response.statusCode, HttpStatus.notFound);
      expect(notes.get('bob-note')!.attachmentUrl, isNull);
      expect(attachments.get('bob-note'), isNull);
    });

    test(
      'bob\'s own note takes it, and so does one named by id alone',
      () async {
        expect(
          (await attach({'id': 'bob-note', 'text': 'For bob', 'user': 'Bob'}))
              .statusCode,
          HttpStatus.ok,
        );
        expect(
          (await attach({'id': 'bob-note', 'text': 'By id'})).statusCode,
          HttpStatus.ok,
        );
        expect(attachments.get('bob-note'), 'By id');
      },
    );

    test('a user that is not a user name is refused', () async {
      final response = await attach({
        'id': 'bob-note',
        'text': 'x',
        'user': 'not a name',
      });

      expect(response.statusCode, HttpStatus.badRequest);
    });

    test('prioritize: another user\'s todo is not found', () async {
      Future<int> prioritize(Map<String, Object?> body) async {
        as(
          'nobody',
          Request.post(
            Uri.parse('http://localhost/simulate/prioritize'),
            body: jsonEncode(body),
          ),
        );
        return (await simulate_prioritize.onRequest(context)).statusCode;
      }

      expect(
        await prioritize({'id': 'bob-1', 'priority': 1, 'user': 'alice'}),
        404,
      );
      expect(
        await prioritize({'id': 'bob-1', 'priority': 1, 'user': 'bob'}),
        200,
      );
    });

    group('complete', () {
      setUp(() {
        final overdue = t0.subtract(const Duration(days: 1));
        todos
          ..create(todo('alice-late', 'alice', due: overdue))
          ..create(todo('bob-late', 'bob', due: overdue));
      });

      Future<List<String>> complete(String body) async {
        as(
          'nobody',
          Request.post(
            Uri.parse('http://localhost/simulate/complete'),
            body: body,
          ),
        );
        final json = jsonDecode(
          await (await simulate_complete.onRequest(context)).body(),
        ) as Map<String, dynamic>;
        return [for (final todo in json['todos'] as List) todo['id'] as String];
      }

      test('completes the named user\'s overdue todos only', () async {
        expect(await complete(jsonEncode({'user': 'bob'})), ['bob-late']);
        expect(todos.get('alice-late')!.completed, isFalse);
      });

      test('without a user acts for the first user that ever signed '
          'in', () async {
        users
          ..login('bob')
          ..login('alice');

        expect(await complete(''), ['bob-late']);
      });

      test('without a user and before anybody signed in, acts for '
          'alice', () async {
        expect(await complete(''), ['alice-late']);
      });
    });
  });
}
