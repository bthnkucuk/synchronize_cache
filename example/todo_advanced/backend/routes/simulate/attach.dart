import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart' show deviceOf;
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/attach` — body:
/// `{"id": "<note id>", "text": "…", "user"?: "alice"}`.
///
/// "Another device attached a transcript to this note." The text is stored
/// behind `GET /attachments/{id}`, the note's `attachment_url` starts
/// pointing at it and its `updated_at` is bumped, so the next pull brings the
/// address — never the text. What a client does with that address, and how
/// long it takes to get the document, is its own problem; `/simulate/delay`
/// with `{"target": "attachments"}` and `/simulate/fail_attachments` make the
/// unpleasant answers reproducible.
///
/// The URL is absolute and derived from the request, so an app on a second
/// device gets an address it can actually reach: call the server by its LAN
/// address and the note points at that same host.
///
/// With a token or a `user` the note has to be that user's, otherwise `404`
/// — the answer the sync API gives for somebody else's record. The
/// attachment is then that user's too: `GET /attachments/{id}` hands it to
/// them and to nobody else.
///
/// The counterpart for the note's own fields is `/simulate/edit_note`.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;

    final id = json['id'] as String?;
    final text = json['text'] as String?;
    final user = actingUserIfAny(context, json['user']);

    if (id == null || id.isEmpty) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'Missing required field: id'},
      );
    }
    if (text == null || text.isEmpty || text.length > 100000) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'text is required and must be 1-100000 characters'},
      );
    }

    final note = context.read<SimulationService>().attachToNote(
      id,
      text: text,
      url: _attachmentUrl(context.request.uri, id),
      user: user,
      device: deviceOf(context.request, json['device']),
    );

    if (note == null) {
      return Response.json(statusCode: 404, body: {'error': 'Note not found'});
    }

    return Response.json(
      body: {'message': 'Attachment stored', 'note': note.toJson()},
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

/// The absolute URL of `GET /attachments/{id}` on the host [request] reached.
///
/// Built field by field rather than with `Uri.replace`, which would keep the
/// query string of the request this is answering.
Uri _attachmentUrl(Uri request, String id) => Uri(
  scheme: request.scheme,
  host: request.host,
  port: request.hasPort ? request.port : null,
  path: '/attachments/$id',
);
