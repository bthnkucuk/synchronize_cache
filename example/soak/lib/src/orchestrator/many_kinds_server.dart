import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/api/cases_api.dart' show parseCaseRecord;
import 'package:demo_backend/api/sync_api.dart';
import 'package:demo_backend/auth/authentication.dart' show bearerToken;
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/models/case_record.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/simulation_service.dart';

/// The demo backend's sync API — `SyncApi` over a `CaseRecordRepository`,
/// the code behind `/todos` and the cases' kinds — for any kind a request
/// names, with the backend's own sign-in (`UserDirectory`).
///
/// The demo's routes serve ten kinds; a run of fifty needs fifty. Nothing
/// of the contract is new here: paging, versions, conflicts and tombstones
/// are the backend's classes. What is left out is what a many-kinds run
/// does not use: the live feed, `/batch`, the `/simulate/*` hooks.
final class ManyKindsServer {
  new _(this._server);

  final HttpServer _server;

  Uri get baseUrl => Uri.parse('http://localhost:${_server.port}');

  static Future<ManyKindsServer> start() async {
    final users = UserDirectory();
    final records = <String, CaseRecordRepository>{};
    final simulations = SimulationService(
      TodoRepository(),
      NoteRepository(),
      AttachmentStore(),
    );
    Future<Response> handle(RequestContext context) async {
      final request = context.request;
      final segments = request.uri.pathSegments;
      if (segments case ['health']) return Response(body: 'ok');
      if (segments case ['auth', 'login']) {
        final body = jsonDecode(await request.body()) as Map<String, Object?>;
        final credentials = users.login(body['user']! as String);
        return Response.json(
          body: {'userId': credentials.userId, 'token': credentials.token},
        );
      }
      final user = users.userOf(bearerToken(request.headers['authorization']));
      if (user == null) {
        return Response.json(statusCode: 401, body: {'error': 'sign in'});
      }
      if (segments.isEmpty || segments.length > 2) {
        return Response(statusCode: 404);
      }
      final kind = segments.first;
      final api = SyncApi<CaseRecord>(
        kind: kind,
        userId: user,
        repository: records.putIfAbsent(
          kind,
          () => CaseRecordRepository(kind: kind),
        ),
        simulations: simulations,
        parse: (id, userId, json, now) =>
            parseCaseRecord(kind, id, userId, json, now),
        notFoundMessage: 'Record not found',
      );
      return segments.length == 1
          ? api.collection(request)
          : api.entity(request, segments[1]);
    }

    final server = await serve(handle, InternetAddress.loopbackIPv4, 0);
    return ManyKindsServer._(server);
  }

  Future<void> close() => _server.close(force: true);
}
