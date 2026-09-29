import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/cases_api.dart';

/// `GET`, `PUT` (with the `_baseUpdatedAt` version check) and `DELETE`
/// (soft) of `/readings/{id}`, exactly like `/todos/{id}` (`caseApi`).
Future<Response> onRequest(RequestContext context, String id) =>
    caseApi(context, 'readings').entity(context.request, id);
