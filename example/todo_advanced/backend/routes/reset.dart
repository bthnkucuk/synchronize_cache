import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/case_record_repository.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// Reset endpoint for testing.
///
/// `POST /reset` — body (optional): `{"user": "alice"}`.
///
/// Clears the caller's data, and nobody else's: their todos, notes and
/// records of the conflict-strategy cases (`cases`: how many), tombstones
/// included; the attachment texts their notes pointed at — a
/// document whose note is gone would only make the next demo confusing; and
/// whatever they armed under `/simulate/*`. The caller is the user of the
/// token the request carries, or else the `user` it names — one of the two
/// is required, so that two people on one demo backend cannot wipe each
/// other's work. Tokens stay valid. Answers
/// `{"status": "cleared", "user": "alice", "todos": 3, "notes": 1}`.
/// Everybody's data goes with a restart of the server.
///
/// It deliberately sends no `changed` frames on `/ws`: a reset can wipe
/// hundreds of records, and a frame per record would be a storm. Connected
/// apps notice the empty server at their next pull.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.body();
    final json = body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final user = actingUser(context, json['user']);

    final todos = context.read<TodoRepository>().clearUser(user);
    final notes = context.read<NoteRepository>().clearUser(user);
    final cases = context.read<CaseRecords>().clearUser(user);
    final attachments = context.read<AttachmentStore>();
    for (final note in notes) {
      attachments.remove(note.id);
    }
    context.read<SimulationService>().resetUser(user);

    return Response.json(
      body: {
        'status': 'cleared',
        'user': user,
        'todos': todos.length,
        'notes': notes.length,
        'cases': cases,
      },
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }
}
