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

import '../../routes/simulate/attach.dart' as simulate_attach;
import '../../routes/simulate/bare_conflict.dart' as simulate_bare_conflict;
import '../../routes/simulate/complete.dart' as simulate_complete;
import '../../routes/simulate/delay.dart' as simulate_delay;
import '../../routes/simulate/edit_note.dart' as simulate_edit_note;
import '../../routes/simulate/empty_page.dart' as simulate_empty_page;
import '../../routes/simulate/fail_attachments.dart'
    as simulate_fail_attachments;
import '../../routes/simulate/fail_lists.dart' as simulate_fail_lists;
import '../../routes/simulate/fail_writes.dart' as simulate_fail_writes;
import '../../routes/simulate/prioritize.dart' as simulate_prioritize;
import '../../routes/simulate/reminder.dart' as simulate_reminder;
import '../../routes/simulate/state.dart' as simulate_state;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late TodoRepository repository;
  late NoteRepository noteRepository;
  late AttachmentStore attachments;
  late SimulationService simulationService;
  late UserDirectory users;
  late _MockRequestContext context;

  /// The user whose token the request carries — `null` for none.
  void signedIn(String? user) {
    when(() => context.read<AuthenticatedUser?>())
        .thenReturn(user == null ? null : AuthenticatedUser(user));
  }

  setUp(() {
    users = UserDirectory();
    repository = TodoRepository();
    noteRepository = NoteRepository();
    attachments = AttachmentStore();
    simulationService = SimulationService(
      repository,
      noteRepository,
      attachments,
    );
    context = _MockRequestContext();
    when(() => context.read<SimulationService>()).thenReturn(simulationService);
    when(() => context.read<UserDirectory>()).thenReturn(users);
    // Alice's app arms these with her token, as the Sync lab does; the
    // tests of a `curl` without one say so.
    signedIn('alice');
  });

  tearDown(() {
    repository.clear();
    noteRepository.clear();
    attachments.clear();
  });

  // Every armed experiment is the caller's: two people on one demo backend
  // never use up, see or clear each other's.
  group('whose experiment', () {
    Future<Response> arm(String path, Map<String, Object?> body) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/$path'),
          body: jsonEncode(body),
        ),
      );
      return switch (path) {
        'fail_writes' => simulate_fail_writes.onRequest(context),
        'delay' => simulate_delay.onRequest(context),
        _ => throw ArgumentError(path),
      };
    }

    Future<Map<String, dynamic>> state({String query = ''}) async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/state$query')),
      );
      final response = simulate_state.onRequest(context);
      expect(response.statusCode, HttpStatus.ok);
      return jsonDecode(await response.body()) as Map<String, dynamic>;
    }

    test('what alice arms, only her requests use up', () async {
      await arm('fail_writes', {'status': 503, 'requests': 1});

      expect(simulationService.takeWriteFailure(user: 'bob'), isNull);
      expect(simulationService.takeWriteFailure(user: 'alice'), 503);
    });

    test('GET /simulate/state lists the caller\'s armed hooks and nobody '
        'else\'s, with what is left of them', () async {
      await arm('fail_writes', {'status': 422, 'requests': 5, 'id': 'todo-1'});
      await arm('delay', {'milliseconds': 6000});
      simulationService.failNextAttachments(user: 'bob', status: 503);
      simulationService.takeWriteFailure(user: 'alice', entityId: 'todo-1');

      expect(await state(), {
        'user': 'alice',
        'armed': {
          'fail_writes': {'status': 422, 'requests': 4, 'id': 'todo-1'},
          'delay': {'milliseconds': 6000, 'requests': 1, 'target': 'api'},
        },
      });
    });

    test('a used-up or disarmed hook is not in the state', () async {
      await arm('fail_writes', {'status': 401, 'requests': 1});
      simulationService.takeWriteFailure(user: 'alice');
      await arm('delay', {'milliseconds': 6000});
      await arm('delay', {'milliseconds': 0, 'requests': 0});

      expect((await state())['armed'], isEmpty);
    });

    test('disarming clears the caller\'s own, and leaves bob\'s', () async {
      simulationService.failNextWrites(user: 'bob', status: 503, count: 3);
      await arm('fail_writes', {'status': 503, 'requests': 3});

      await arm('fail_writes', {'status': 503, 'requests': 0});

      expect(simulationService.takeWriteFailure(user: 'alice'), isNull);
      expect(simulationService.takeWriteFailure(user: 'bob'), 503);
    });

    test('without a token a hook arms for the user it names — the curl '
        'examples', () async {
      signedIn(null);

      final response = await arm('fail_writes', {
        'status': 503,
        'requests': 1,
        'user': 'Bob',
      });

      expect(response.statusCode, HttpStatus.ok);
      expect(simulationService.takeWriteFailure(user: 'bob'), 503);
      expect(await state(query: '?user=bob'), {'user': 'bob', 'armed': {}});
    });

    test('a hook that names nobody is refused, and arms nothing', () async {
      signedIn(null);

      final response = await arm('fail_writes', {'status': 503});

      expect(response.statusCode, HttpStatus.badRequest);
      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Authorization: Bearer'));
      expect(body['error'], contains('{"user": "alice"}'));
    });

    test('a token cannot arm anything for somebody else', () async {
      final response = await arm('fail_writes', {'status': 503, 'user': 'bob'});

      expect(response.statusCode, HttpStatus.forbidden);
      expect(simulationService.takeWriteFailure(user: 'bob'), isNull);
    });

    test('with a token, "another device" acts on the token\'s user\'s '
        'records only', () async {
      repository.create(
        Todo(
          id: 'bobs-todo',
          userId: 'bob',
          title: 'His',
          updatedAt: DateTime.utc(2024),
        ),
      );
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/prioritize'),
          body: jsonEncode({'id': 'bobs-todo', 'priority': 1}),
        ),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, HttpStatus.notFound);
      expect(repository.get('bobs-todo')!.priority, 3);
    });
  });

  group('POST /simulate/reminder', () {
    test('adds reminder to existing todo', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/reminder'),
          body: jsonEncode({'id': 'todo-1', 'text': 'Remember to check this!'}),
        ),
      );

      final response = await simulate_reminder.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['message'], 'Reminder added');
      expect(body['todo']['description'], contains('Remember to check this!'));
    });

    test('returns 404 for non-existent todo', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/reminder'),
          body: jsonEncode({'id': 'non-existent', 'text': 'Some reminder'}),
        ),
      );

      final response = await simulate_reminder.onRequest(context);

      expect(response.statusCode, HttpStatus.notFound);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'Todo not found');
    });

    test('returns 400 when missing required fields', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/reminder'),
          body: jsonEncode({'id': 'todo-1'}),
        ),
      );

      final response = await simulate_reminder.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Missing required fields'));
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/reminder')),
      );

      final response = await simulate_reminder.onRequest(context);

      expect(response.statusCode, 405);
    });
  });

  group('POST /simulate/complete', () {
    test('auto-completes overdue todos', () async {
      final now = DateTime.now().toUtc();
      final yesterday = now.subtract(const Duration(days: 1));

      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Overdue todo',
          dueDate: yesterday,
          completed: false,
          updatedAt: now,
        ),
      );
      repository.create(
        Todo(
          id: 'todo-2',
          userId: 'alice',
          title: 'Not overdue',
          dueDate: now.add(const Duration(days: 1)),
          completed: false,
          updatedAt: now,
        ),
      );
      repository.create(
        Todo(
          id: 'todo-3',
          userId: 'alice',
          title: 'Already completed',
          dueDate: yesterday,
          completed: true,
          updatedAt: now,
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(Uri.parse('http://localhost/simulate/complete')),
      );

      final response = await simulate_complete.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['message'], contains('1'));
      expect(body['todos'], hasLength(1));
      expect(body['todos'][0]['id'], 'todo-1');
      expect(body['todos'][0]['completed'], true);
    });

    test('returns empty list when no overdue todos', () async {
      final now = DateTime.now().toUtc();

      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Future todo',
          dueDate: now.add(const Duration(days: 1)),
          completed: false,
          updatedAt: now,
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(Uri.parse('http://localhost/simulate/complete')),
      );

      final response = await simulate_complete.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['todos'], isEmpty);
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/complete')),
      );

      final response = await simulate_complete.onRequest(context);

      expect(response.statusCode, 405);
    });
  });

  group('POST /simulate/prioritize', () {
    test('changes priority of existing todo', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Test',
          priority: 3,
          updatedAt: now,
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/prioritize'),
          body: jsonEncode({'id': 'todo-1', 'priority': 1}),
        ),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['message'], 'Priority changed');
      expect(body['todo']['priority'], 1);
    });

    test('returns 404 for non-existent todo', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/prioritize'),
          body: jsonEncode({'id': 'non-existent', 'priority': 1}),
        ),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, HttpStatus.notFound);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'Todo not found');
    });

    test('returns 400 when priority is out of range', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/prioritize'),
          body: jsonEncode({'id': 'todo-1', 'priority': 10}),
        ),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Priority must be between 1 and 5'));
    });

    test('returns 400 when missing required fields', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/prioritize'),
          body: jsonEncode({'id': 'todo-1'}),
        ),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Missing required fields'));
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/prioritize')),
      );

      final response = await simulate_prioritize.onRequest(context);

      expect(response.statusCode, 405);
    });
  });

  group('POST /simulate/bare_conflict', () {
    test('arms exactly the requested number of writes', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/bare_conflict'),
          body: jsonEncode({'requests': 2}),
        ),
      );

      final response = await simulate_bare_conflict.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);
      expect(simulationService.takeBareConflict(user: 'alice'), isTrue);
      expect(simulationService.takeBareConflict(user: 'alice'), isTrue);
      expect(simulationService.takeBareConflict(user: 'alice'), isFalse);
    });

    test('defaults to one write and rejects nonsense', () async {
      when(() => context.request).thenReturn(
        Request.post(Uri.parse('http://localhost/simulate/bare_conflict')),
      );
      expect(
        (await simulate_bare_conflict.onRequest(context)).statusCode,
        HttpStatus.ok,
      );
      expect(simulationService.takeBareConflict(user: 'alice'), isTrue);
      expect(simulationService.takeBareConflict(user: 'alice'), isFalse);

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/bare_conflict'),
          body: jsonEncode({'requests': 0}),
        ),
      );
      expect(
        (await simulate_bare_conflict.onRequest(context)).statusCode,
        HttpStatus.badRequest,
      );
    });
  });

  group('POST /simulate/fail_writes', () {
    test(
      'arms the status for exactly the requested number of writes',
      () async {
        when(() => context.request).thenReturn(
          Request.post(
            Uri.parse('http://localhost/simulate/fail_writes'),
            body: jsonEncode({'status': 401, 'requests': 2}),
          ),
        );

        final response = await simulate_fail_writes.onRequest(context);

        expect(response.statusCode, HttpStatus.ok);
        expect(simulationService.takeWriteFailure(user: 'alice'), 401);
        expect(simulationService.takeWriteFailure(user: 'alice'), 401);
        expect(simulationService.takeWriteFailure(user: 'alice'), isNull);
      },
    );

    test('rejects a status that is not a failure', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/fail_writes'),
          body: jsonEncode({'status': 200}),
        ),
      );

      final response = await simulate_fail_writes.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);
      expect(simulationService.takeWriteFailure(user: 'alice'), isNull);
    });

    test('an armed id fails only that record, and only it uses up a '
        'slot', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/fail_writes'),
          body: jsonEncode({'status': 422, 'requests': 2, 'id': 'poisoned'}),
        ),
      );

      final response = await simulate_fail_writes.onRequest(context);
      expect(response.statusCode, HttpStatus.ok);

      // Other records keep flowing, and do not eat the armed slots.
      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'healthy'),
        isNull,
      );
      expect(simulationService.takeWriteFailure(user: 'alice'), isNull);

      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'poisoned'),
        422,
      );
      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'poisoned'),
        422,
      );
      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'poisoned'),
        isNull,
      );
    });

    test('arming without an id goes back to failing every write', () async {
      simulationService.failNextWrites(
        user: 'alice',
        status: 422,
        count: 1,
        entityId: 'poisoned',
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/fail_writes'),
          body: jsonEncode({'status': 503, 'requests': 1}),
        ),
      );
      await simulate_fail_writes.onRequest(context);

      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'anything'),
        503,
      );
    });
  });

  group('POST /simulate/empty_page', () {
    test('arms exactly the requested number of list requests', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/empty_page'),
          body: jsonEncode({'pages': 1}),
        ),
      );

      final response = await simulate_empty_page.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);
      expect(simulationService.takeEmptyPage(user: 'alice'), isTrue);
      expect(simulationService.takeEmptyPage(user: 'alice'), isFalse);
    });

    test('an armed kind is not consumed by the other kind', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/empty_page'),
          body: jsonEncode({'pages': 1, 'kind': 'notes'}),
        ),
      );

      expect(
        (await simulate_empty_page.onRequest(context)).statusCode,
        HttpStatus.ok,
      );
      expect(
        simulationService.takeEmptyPage(user: 'alice', kind: 'todos'),
        isFalse,
      );
      expect(
        simulationService.takeEmptyPage(user: 'alice', kind: 'notes'),
        isTrue,
      );
      expect(
        simulationService.takeEmptyPage(user: 'alice', kind: 'notes'),
        isFalse,
      );
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/empty_page')),
      );

      expect((await simulate_empty_page.onRequest(context)).statusCode, 405);
    });
  });

  // QA 2026-09-28 F21 / RT-1: a sync pulls every kind at once, so a cut
  // counted over all of them landed on another kind — and one 503 was
  // retried away by the transport.
  group('POST /simulate/fail_lists', () {
    Future<Response> arm(Map<String, Object?> body) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/fail_lists'),
          body: jsonEncode(body),
        ),
      );
      return simulate_fail_lists.onRequest(context);
    }

    test('scoped by kind: only that kind counts and fails; the others go '
        'through and are not counted', () async {
      final response = await arm({
        'kind': 'tags',
        'after': 1,
        'requests': 2,
        'status': 503,
      });
      expect(response.statusCode, HttpStatus.ok);
      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['kind'], 'tags');
      expect(body['requests'], 2);

      // Every other kind of the same sync: through, uncounted.
      for (final kind in ['todos', 'notes', 'preferences', 'progress']) {
        expect(
          simulationService.takeListFailure(user: 'alice', kind: kind),
          isNull,
          reason: kind,
        );
      }
      // The tags' first page, then two failures in a row — as many as the
      // demo's transport tries — then the rest.
      expect(
        [
          for (var i = 0; i < 4; i++)
            simulationService.takeListFailure(user: 'alice', kind: 'tags'),
        ],
        [null, 503, 503, null],
      );
    });

    test('without a kind it counts every list request, as before', () async {
      await arm({'after': 1, 'requests': 1});

      expect(
        simulationService.takeListFailure(user: 'alice', kind: 'todos'),
        isNull,
      );
      expect(
        simulationService.takeListFailure(user: 'alice', kind: 'notes'),
        503,
      );
      expect(
        simulationService.takeListFailure(user: 'alice', kind: 'tags'),
        isNull,
      );
    });

    test('the armed kind shows in the state', () async {
      await arm({'kind': 'tags', 'after': 1, 'requests': 2});

      expect(simulationService.armedFor('alice')['fail_lists'], {
        'after': 1,
        'requests': 2,
        'status': 503,
        'kind': 'tags',
      });
    });

    test('rejects an empty kind', () async {
      final response = await arm({'kind': '', 'requests': 2});

      expect(response.statusCode, HttpStatus.badRequest);
      expect(
        simulationService.takeListFailure(user: 'alice', kind: ''),
        isNull,
      );
    });
  });

  group('POST /simulate/edit_note', () {
    test('changes only the fields that were sent', () async {
      noteRepository.create(
        Note(
          id: 'note-1',
          userId: 'alice',
          title: 'Original title',
          body: 'Original body',
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'note-1', 'body': 'Edited elsewhere'}),
        ),
      );

      final response = await simulate_edit_note.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['message'], 'Note edited');
      expect(body['note']['body'], 'Edited elsewhere');
      expect(body['note']['title'], 'Original title');
    });

    test('bumps the version so the next pull sees it', () async {
      final before = DateTime.utc(2024);
      noteRepository.create(
        Note(
          id: 'note-1',
          userId: 'alice',
          title: 'Original',
          updatedAt: before,
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'note-1', 'title': 'Edited elsewhere'}),
        ),
      );

      await simulate_edit_note.onRequest(context);

      expect(noteRepository.get('note-1')!.updatedAt.isAfter(before), isTrue);
    });

    test('returns 404 for a non-existent note', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'nope', 'title': 'Edited'}),
        ),
      );

      final response = await simulate_edit_note.onRequest(context);

      expect(response.statusCode, HttpStatus.notFound);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'Note not found');
    });

    test('returns 404 for a deleted note', () async {
      noteRepository
        ..create(
          Note(
            id: 'note-1',
            userId: 'alice',
            title: 'Gone',
            updatedAt: DateTime.utc(2024),
          ),
        )
        ..delete('note-1', userId: 'alice');

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'note-1', 'title': 'Edited'}),
        ),
      );

      expect(
        (await simulate_edit_note.onRequest(context)).statusCode,
        HttpStatus.notFound,
      );
    });

    test('refuses a title no client could store, and changes '
        'nothing', () async {
      noteRepository.create(
        Note(
          id: 'note-1',
          userId: 'alice',
          title: 'Original',
          updatedAt: DateTime.utc(2024),
        ),
      );

      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'note-1', 'title': 'x' * 256}),
        ),
      );

      final response = await simulate_edit_note.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);
      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('at most 255 characters'));
      expect(noteRepository.get('note-1')!.title, 'Original');
    });

    test('returns 400 when nothing would change', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'id': 'note-1'}),
        ),
      );

      final response = await simulate_edit_note.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('at least one of'));
    });

    test('returns 400 when the id is missing', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/edit_note'),
          body: jsonEncode({'title': 'Edited'}),
        ),
      );

      final response = await simulate_edit_note.onRequest(context);

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Missing required field'));
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/edit_note')),
      );

      expect((await simulate_edit_note.onRequest(context)).statusCode, 405);
    });
  });

  group('POST /simulate/attach', () {
    Future<Response> attach(
      Object? body, {
      String origin = 'http://localhost',
    }) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('$origin/simulate/attach'),
          body: jsonEncode(body),
        ),
      );
      return simulate_attach.onRequest(context);
    }

    void givenNote({DateTime? updatedAt}) {
      noteRepository.create(
        Note(
          id: 'note-1',
          userId: 'alice',
          title: 'Interview',
          updatedAt: updatedAt ?? DateTime.now().toUtc(),
        ),
      );
    }

    test('stores the text and points the note at it', () async {
      givenNote();

      final response = await attach({
        'id': 'note-1',
        'text': 'The transcript of the interview.',
      });

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['message'], 'Attachment stored');
      expect(
        body['note']['attachment_url'],
        'http://localhost/attachments/note-1',
      );
      expect(
        noteRepository.get('note-1')!.attachmentUrl,
        'http://localhost/attachments/note-1',
      );
      // The text is the one thing that does NOT travel with the note.
      expect(body['note'].containsKey('text'), isFalse);
      expect(attachments.get('note-1'), 'The transcript of the interview.');
    });

    test('the address names the host the caller reached', () async {
      givenNote();

      final response = await attach({
        'id': 'note-1',
        'text': 'The transcript.',
      }, origin: 'http://192.168.1.5:8080');

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(
        body['note']['attachment_url'],
        'http://192.168.1.5:8080/attachments/note-1',
      );
    });

    test('bumps the version so the next pull carries the address', () async {
      final before = DateTime.utc(2024);
      givenNote(updatedAt: before);

      await attach({'id': 'note-1', 'text': 'The transcript.'});

      expect(noteRepository.get('note-1')!.updatedAt.isAfter(before), isTrue);
    });

    test('announces the change, like every other write', () async {
      final announced = <String>[];
      final notes =
          NoteRepository(
            onChanged: ({
              required kind,
              required id,
              required userId,
              required at,
              device,
            }) => announced.add('$kind/$id'),
          )..create(
            Note(
              id: 'note-1',
              userId: 'alice',
              title: 'Interview',
              updatedAt: DateTime.utc(2024),
            ),
          );
      announced.clear();
      when(() => context.read<SimulationService>())
          .thenReturn(SimulationService(repository, notes, attachments));

      await attach({'id': 'note-1', 'text': 'The transcript.'});

      expect(announced, ['notes/note-1']);
    });

    test('a second attachment replaces the text behind the same '
        'address', () async {
      givenNote();

      await attach({'id': 'note-1', 'text': 'First pass.'});
      final response = await attach({'id': 'note-1', 'text': 'Corrected.'});

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(
        body['note']['attachment_url'],
        'http://localhost/attachments/note-1',
      );
      expect(attachments.get('note-1'), 'Corrected.');
    });

    test('returns 404 for a note that does not exist, and stores '
        'nothing', () async {
      final response = await attach({'id': 'nope', 'text': 'The transcript.'});

      expect(response.statusCode, HttpStatus.notFound);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'Note not found');
      expect(attachments.get('nope'), isNull);
    });

    test('returns 404 for a deleted note', () async {
      givenNote();
      noteRepository.delete('note-1', userId: 'alice');

      final response = await attach({
        'id': 'note-1',
        'text': 'The transcript.',
      });

      expect(response.statusCode, HttpStatus.notFound);
      expect(attachments.get('note-1'), isNull);
    });

    test('returns 400 when the id is missing', () async {
      final response = await attach({'text': 'The transcript.'});

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('Missing required field'));
    });

    test('returns 400 when there is no text to attach', () async {
      givenNote();

      for (final body in [
        const <String, Object?>{'id': 'note-1'},
        const {'id': 'note-1', 'text': ''},
        const {'id': 'note-1', 'text': 42},
      ]) {
        final response = await attach(body);

        expect(response.statusCode, HttpStatus.badRequest);
        expect(noteRepository.get('note-1')!.attachmentUrl, isNull);
      }
    });

    test('returns 405 for non-POST methods', () async {
      when(
        () => context.request,
      ).thenReturn(Request.get(Uri.parse('http://localhost/simulate/attach')));

      expect((await simulate_attach.onRequest(context)).statusCode, 405);
    });
  });

  group('POST /simulate/fail_attachments', () {
    Future<Response> arm(Object? body) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/fail_attachments'),
          body: jsonEncode(body),
        ),
      );
      return simulate_fail_attachments.onRequest(context);
    }

    test('arms exactly the requested number of downloads', () async {
      final response = await arm({'requests': 2, 'status': 503});

      expect(response.statusCode, HttpStatus.ok);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), 503);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), 503);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), isNull);
    });

    test('defaults to one 503 and disarms with requests: 0', () async {
      expect((await arm(const <String, Object?>{})).statusCode, HttpStatus.ok);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), 503);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), isNull);

      await arm({'requests': 5, 'status': 404});
      expect((await arm({'requests': 0})).statusCode, HttpStatus.ok);
      expect(simulationService.takeAttachmentFailure(user: 'alice'), isNull);
    });

    test('rejects a status that is not a failure', () async {
      final response = await arm({'status': 200});

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('status 400-599'));
      expect(simulationService.takeAttachmentFailure(user: 'alice'), isNull);
    });

    // The whole point of a separate simulation: the note keeps syncing while
    // its document cannot be fetched, so neither experiment may eat the
    // other's slots.
    test('nothing else consumes the armed downloads', () async {
      await arm({'requests': 1, 'status': 503});

      expect(
        simulationService.takeWriteFailure(user: 'alice', entityId: 'note-1'),
        isNull,
      );
      expect(simulationService.takeListFailure(user: 'alice'), isNull);
      expect(
        simulationService.takeEmptyPage(user: 'alice', kind: 'notes'),
        isFalse,
      );
      expect(
        simulationService.takeDelay(DelayTarget.api, user: 'alice'),
        Duration.zero,
      );
      expect(simulationService.takeBareConflict(user: 'alice'), isFalse);

      expect(simulationService.takeAttachmentFailure(user: 'alice'), 503);
    });

    test('arming it leaves the sync API simulations alone', () async {
      simulationService
        ..failNextWrites(user: 'alice', status: 401)
        ..failListsAfter(user: 'alice', after: 0);

      await arm({'requests': 1, 'status': 503});

      expect(simulationService.takeWriteFailure(user: 'alice'), 401);
      expect(simulationService.takeListFailure(user: 'alice'), 503);
    });

    test('returns 405 for non-POST methods', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/fail_attachments')),
      );

      expect(
        (await simulate_fail_attachments.onRequest(context)).statusCode,
        405,
      );
    });
  });

  group('POST /simulate/delay', () {
    Future<Response> arm(Object? body) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/delay'),
          body: jsonEncode(body),
        ),
      );
      return simulate_delay.onRequest(context);
    }

    test('without a target it stalls the sync API, never a '
        'download', () async {
      final response = await arm({'milliseconds': 6000, 'requests': 1});

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['target'], 'api');

      expect(
        simulationService.takeDelay(DelayTarget.attachments, user: 'alice'),
        Duration.zero,
      );
      expect(
        simulationService.takeDelay(DelayTarget.api, user: 'alice'),
        const Duration(milliseconds: 6000),
      );
    });

    test('target attachments stalls the downloads only', () async {
      await arm({'milliseconds': 6000, 'requests': 2, 'target': 'attachments'});

      expect(
        simulationService.takeDelay(DelayTarget.api, user: 'alice'),
        Duration.zero,
      );
      expect(
        simulationService.takeDelay(DelayTarget.attachments, user: 'alice'),
        const Duration(milliseconds: 6000),
      );
      expect(
        simulationService.takeDelay(DelayTarget.attachments, user: 'alice'),
        const Duration(milliseconds: 6000),
      );
      expect(
        simulationService.takeDelay(DelayTarget.attachments, user: 'alice'),
        Duration.zero,
      );
    });

    test('rejects a target nobody can serve', () async {
      final response = await arm({
        'milliseconds': 6000,
        'target': 'attachment',
      });

      expect(response.statusCode, HttpStatus.badRequest);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], contains('api, attachments'));
      expect(
        simulationService.takeDelay(DelayTarget.api, user: 'alice'),
        Duration.zero,
      );
      expect(
        simulationService.takeDelay(DelayTarget.attachments, user: 'alice'),
        Duration.zero,
      );
    });

    test('rejects a delay that is not a duration a demo survives', () async {
      expect(
        (await arm({'milliseconds': 60001})).statusCode,
        HttpStatus.badRequest,
      );
      expect(
        (await arm(const <String, Object?>{})).statusCode,
        HttpStatus.badRequest,
      );
    });

    test('returns 405 for non-POST methods', () async {
      when(
        () => context.request,
      ).thenReturn(Request.get(Uri.parse('http://localhost/simulate/delay')));

      expect((await simulate_delay.onRequest(context)).statusCode, 405);
    });
  });
}
