import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /checklist_items` — the sync pull — and `POST /checklist_items`:
/// the children of `/checklists`, served exactly like `/todos`
/// (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'checklist_items').collection(context.request);
