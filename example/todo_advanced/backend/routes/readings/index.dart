import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /readings` — the sync pull — and `POST /readings`: a kind of
/// the feature tables, served exactly like `/todos` (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'readings').collection(context.request);
