import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/models/todo.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// The `/todos` endpoints for the signed-in caller, built from what the
/// middleware provides.
SyncApi<Todo> todosApi(RequestContext context) => SyncApi<Todo>(
  kind: 'todos',
  userId: context.read<AuthenticatedUser>().id,
  repository: context.read<TodoRepository>(),
  simulations: context.read<SimulationService>(),
  parse: parseTodo,
  notFoundMessage: 'Todo not found',
);

/// Reads [userId]'s todo out of a request body, or throws [InvalidRecord].
///
/// Out-of-range values are clamped rather than rejected, because a sync
/// client cannot show a `400` to anyone: the write is already in its outbox.
/// A `user_id` in the body is ignored: the record belongs to the caller.
Todo parseTodo(
  String id,
  String userId,
  Map<String, dynamic> json,
  DateTime now,
) {
  final title = requiredTitle(json);
  final priority = (json['priority'] as int? ?? 3).clamp(1, 5);

  // Parse due_date safely (type-check before cast).
  DateTime? dueDate;
  final dueDateValue = json['due_date'];
  if (dueDateValue is String) {
    dueDate = DateTime.tryParse(dueDateValue);
  }

  final deviceId = json['device_id'];
  return Todo(
    id: id,
    userId: userId,
    deviceId: deviceId is String ? deviceId : null,
    title: title,
    description: json['description'] as String?,
    completed: json['completed'] as bool? ?? false,
    priority: priority,
    dueDate: dueDate,
    updatedAt: now,
  );
}
