import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// `POST /simulate/edit_note` — body:
/// `{"id": "…", "title": "…", "body": "…", "user"?: "alice"}`.
///
/// "Another device edited this note." Both fields are optional and only the
/// ones that are present change, so you can edit the body here while the app
/// edits the title — the case where the notes conflict strategy merges the
/// two versions without asking anybody.
///
/// With a token or a `user` the note has to be that user's, otherwise
/// `404`. A `title` follows the rules of the sync API — at most
/// [maxTitleLength] characters — because another device's edit is still a
/// record every client must be able to store.
///
/// The counterpart for todos is `/simulate/prioritize` and
/// `/simulate/reminder`.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405);
  }

  try {
    final json =
        jsonDecode(await context.request.body()) as Map<String, dynamic>;

    final id = json['id'] as String?;
    final title = json['title'] as String?;
    final body = json['body'] as String?;
    final user = actingUserIfAny(context, json['user']);

    if (id == null) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'Missing required field: id'},
      );
    }
    if (title == null && body == null) {
      return Response.json(
        statusCode: 400,
        body: {'error': 'Provide at least one of: title, body'},
      );
    }
    if (title != null) requiredTitle(json);

    final note = context.read<SimulationService>().editNote(
      id,
      title: title,
      body: body,
      user: user,
      device: deviceOf(context.request, json['device']),
    );

    if (note == null) {
      return Response.json(statusCode: 404, body: {'error': 'Note not found'});
    }

    return Response.json(
      body: {'message': 'Note edited', 'note': note.toJson()},
    );
  } on CallerRefused catch (e) {
    return Response.json(statusCode: e.statusCode, body: {'error': e.message});
  } on InvalidRecord catch (e) {
    return Response.json(statusCode: 400, body: {'error': e.message});
  } on Object {
    return Response.json(
      statusCode: 400,
      body: {'error': 'Invalid request body'},
    );
  }
}
