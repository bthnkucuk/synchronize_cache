import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /checklists` — the sync pull — and `POST /checklists`: the parent
/// kind of the feature tables' relations, served exactly like `/todos`
/// (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'checklists').collection(context.request);
