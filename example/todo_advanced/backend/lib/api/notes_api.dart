import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/models/note.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// The `/notes` endpoints, built from what the middleware provides.
SyncApi<Note> notesApi(RequestContext context) {
  final repository = context.read<NoteRepository>();
  return SyncApi<Note>(
    kind: 'notes',
    repository: repository,
    simulations: context.read<SimulationService>(),
    // The record the server holds is what an incomplete write falls back to,
    // so a client that knows nothing about attachments cannot drop one.
    parse: (id, json, now) =>
        parseNote(id, json, now, current: repository.get(id)),
    notFoundMessage: 'Note not found',
  );
}

/// Reads a note out of a request body, or throws [InvalidRecord].
///
/// [current] is the record the server holds under that id, if any. Only
/// `attachment_url` uses it: the attachment belongs to whoever uploaded it,
/// not to the app, so a write that does not mention the field keeps the
/// address the server already has instead of silently dropping the document.
/// A write that does mention it — including with `null` — wins, which is how
/// an attachment is replaced or removed.
Note parseNote(
  String id,
  Map<String, dynamic> json,
  DateTime now, {
  Note? current,
}) {
  return Note(
    id: id,
    title: requiredTitle(json),
    body: json['body'] as String?,
    pinned: json['pinned'] as bool? ?? false,
    attachmentUrl: json.containsKey('attachment_url')
        ? json['attachment_url'] as String?
        : current?.attachmentUrl,
    updatedAt: now,
  );
}
