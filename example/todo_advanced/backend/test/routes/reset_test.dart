import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/models/case_record.dart';
import 'package:todo_advanced_backend/models/note.dart';
import 'package:todo_advanced_backend/models/todo.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/case_record_repository.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

import '../../routes/reset.dart' as reset;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late TodoRepository todos;
  late NoteRepository notes;
  late AttachmentStore attachments;
  late CaseRecords cases;
  late SimulationService simulations;
  late _MockRequestContext context;

  setUp(() {
    todos = TodoRepository();
    notes = NoteRepository();
    attachments = AttachmentStore();
    cases = CaseRecords();
    simulations = SimulationService(todos, notes, attachments, cases);
    context = _MockRequestContext();
    when(() => context.read<TodoRepository>()).thenReturn(todos);
    when(() => context.read<NoteRepository>()).thenReturn(notes);
    when(() => context.read<AttachmentStore>()).thenReturn(attachments);
    when(() => context.read<CaseRecords>()).thenReturn(cases);
    when(() => context.read<SimulationService>()).thenReturn(simulations);
    when(() => context.read<AuthenticatedUser?>()).thenReturn(null);
  });

  /// A todo, a note with an attachment, and an armed failure of [user]'s.
  void seed(String user) {
    final now = DateTime.now().toUtc();
    todos.create(
      Todo(id: '$user-todo', userId: user, title: 'Todo', updatedAt: now),
    );
    notes.create(
      Note(id: '$user-note', userId: user, title: 'Note', updatedAt: now),
    );
    attachments.put('$user-note', 'The transcript.');
    cases['tags']!.create(
      CaseRecord(
        id: '$user-tag',
        userId: user,
        fields: const {'name': 'work'},
        updatedAt: now,
      ),
    );
    simulations.failNextWrites(user: user, status: 503);
  }

  bool hasData(String user) =>
      todos.list(userId: user, includeDeleted: true).isNotEmpty ||
      notes.list(userId: user, includeDeleted: true).isNotEmpty ||
      cases['tags']!.list(userId: user, includeDeleted: true).isNotEmpty ||
      attachments.get('$user-note') != null ||
      simulations.armedFor(user).isNotEmpty;

  Future<Response> post({String? token, Object? body}) {
    when(() => context.read<AuthenticatedUser?>())
        .thenReturn(token == null ? null : AuthenticatedUser(token));
    when(() => context.request).thenReturn(
      Request.post(
        Uri.parse('http://localhost/reset'),
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return reset.onRequest(context);
  }

  test('POST /reset clears the caller\'s records, attachments and armed '
      'simulations — and nobody else\'s', () async {
    seed('alice');
    seed('bob');

    final response = await post(token: 'alice');

    expect(response.statusCode, HttpStatus.ok);
    expect(jsonDecode(await response.body()), {
      'status': 'cleared',
      'user': 'alice',
      'todos': 1,
      'notes': 1,
      'cases': 1,
    });
    expect(hasData('alice'), isFalse);
    expect(todos.get('bob-todo'), isNotNull);
    expect(notes.get('bob-note'), isNotNull);
    expect(cases['tags']!.get('bob-tag'), isNotNull);
    expect(attachments.get('bob-note'), 'The transcript.');
    expect(simulations.armedFor('bob'), contains('fail_writes'));
  });

  test('without a token it clears the user the body names', () async {
    seed('alice');
    seed('bob');

    final response = await post(body: {'user': 'bob'});

    expect(response.statusCode, HttpStatus.ok);
    expect(hasData('bob'), isFalse);
    expect(hasData('alice'), isTrue);
  });

  test('naming nobody is refused, and clears nothing', () async {
    seed('alice');

    final response = await post();

    expect(response.statusCode, HttpStatus.badRequest);
    final body = jsonDecode(await response.body()) as Map<String, dynamic>;
    expect(body['error'], contains('{"user": "alice"}'));
    expect(hasData('alice'), isTrue);
  });

  test('a token cannot reset somebody else', () async {
    seed('bob');

    final response = await post(token: 'alice', body: {'user': 'bob'});

    expect(response.statusCode, HttpStatus.forbidden);
    expect(hasData('bob'), isTrue);
  });

  test('returns 405 for non-POST methods', () async {
    when(() => context.request)
        .thenReturn(Request.get(Uri.parse('http://localhost/reset')));

    expect(
      (await reset.onRequest(context)).statusCode,
      HttpStatus.methodNotAllowed,
    );
  });
}
