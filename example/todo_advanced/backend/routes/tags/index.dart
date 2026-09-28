import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /tags` — the sync pull — and `POST /tags`: a kind of the
/// conflict-strategy cases, served exactly like `/todos` (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'tags').collection(context.request);
