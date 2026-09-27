import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/models/note.dart';
import 'package:todo_advanced_backend/models/todo.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';

import '../../routes/reset.dart' as reset;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late TodoRepository todos;
  late NoteRepository notes;
  late AttachmentStore attachments;
  late _MockRequestContext context;

  setUp(() {
    todos = TodoRepository();
    notes = NoteRepository();
    attachments = AttachmentStore();
    context = _MockRequestContext();
    when(() => context.read<TodoRepository>()).thenReturn(todos);
    when(() => context.read<NoteRepository>()).thenReturn(notes);
    when(() => context.read<AttachmentStore>()).thenReturn(attachments);
  });

  test('POST /reset clears every kind, and the attachments with '
      'them', () async {
    final now = DateTime.now().toUtc();
    todos.create(
      Todo(id: 'todo-1', userId: 'alice', title: 'Todo', updatedAt: now),
    );
    notes.create(
      Note(id: 'note-1', userId: 'alice', title: 'Note', updatedAt: now),
    );
    attachments.put('note-1', 'The transcript.');

    when(() => context.request)
        .thenReturn(Request.post(Uri.parse('http://localhost/reset')));

    final response = reset.onRequest(context);

    expect(response.statusCode, HttpStatus.ok);
    expect(jsonDecode(await response.body()), {'status': 'cleared'});
    expect(todos.list(userId: 'alice', includeDeleted: true), isEmpty);
    expect(notes.list(userId: 'alice', includeDeleted: true), isEmpty);
    expect(attachments.get('note-1'), isNull);
  });

  test('returns 405 for non-POST methods', () {
    when(() => context.request)
        .thenReturn(Request.get(Uri.parse('http://localhost/reset')));

    expect(reset.onRequest(context).statusCode, HttpStatus.methodNotAllowed);
  });
}
