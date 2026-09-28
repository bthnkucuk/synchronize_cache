import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /preferences` — the sync pull — and `POST /preferences`: a kind of the
/// conflict-strategy cases, served exactly like `/todos` (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'preferences').collection(context.request);
