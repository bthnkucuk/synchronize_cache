import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /counters` — the sync pull — and `POST /counters`: a kind of the
/// conflict-strategy cases, served exactly like `/todos` (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'counters').collection(context.request);
