import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/features_api.dart';

/// `POST /batch`: many writes of the generic kinds in one request, each
/// answered on its own (`batch`) — what `RestTransport(enableBatch: true)`
/// sends.
Future<Response> onRequest(RequestContext context) => batch(context);
