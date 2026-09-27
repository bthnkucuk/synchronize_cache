import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `GET /attachments/{id}` — the text a note's `attachment_url` points at.
///
/// Plain text, not JSON: this is the example's *document*, content that does
/// not travel with the record pointing at it. A client has to fetch it on its
/// own, which is where everything can go wrong — and where
/// `POST /simulate/fail_attachments` and `POST /simulate/delay` with
/// `{"target": "attachments"}` come in. The CORS headers that let the web app
/// read this from another origin are added for every route in
/// `routes/_middleware.dart`.
///
/// `404` when nothing was attached under that id: a URL that points at a
/// document which is not there (yet) is an ordinary thing on the web, and a
/// client has to survive it without losing the note.
///
/// An attachment is as private as its note: it needs the signed-in user's
/// token, and the note has to be theirs. Somebody else's is `404`, like one
/// that does not exist — the id alone gives nothing away.
Response onRequest(RequestContext context, String id) {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: 405);
  }

  final caller = context.read<AuthenticatedUser>().id;

  // Armed via `POST /simulate/fail_attachments` by this user, and taken
  // before the lookup so an armed outage covers every download of theirs,
  // not only the ones that exist.
  final failure = context.read<SimulationService>().takeAttachmentFailure(
    user: caller,
  );
  if (failure != null) {
    return Response.json(
      statusCode: failure,
      body: {'error': 'simulated $failure'},
    );
  }

  final note = context.read<NoteRepository>().find(id, userId: caller);
  final text = note == null ? null : context.read<AttachmentStore>().get(id);
  if (text == null) {
    return Response.json(
      statusCode: 404,
      body: {'error': 'Attachment not found'},
    );
  }

  return Response(
    body: text,
    headers: {'Content-Type': 'text/plain; charset=utf-8'},
  );
}
