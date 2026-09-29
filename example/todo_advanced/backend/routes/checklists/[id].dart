import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/features_api.dart';

/// `GET`, `PUT` and `DELETE` of `/checklists/{id}`, like `/todos/{id}` —
/// and a delete tombstones the checklist's items as well
/// (`checklistEntity`).
Future<Response> onRequest(RequestContext context, String id) =>
    checklistEntity(context, id);
