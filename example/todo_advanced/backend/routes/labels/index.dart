import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET /labels` — the sync pull — and `POST /labels`: a kind of
/// the feature tables, served exactly like `/todos` (`caseApi`).
Future<Response> onRequest(RequestContext context) =>
    caseApi(context, 'labels').collection(context.request);
