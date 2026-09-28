import 'package:json_annotation/json_annotation.dart';
import 'package:todo_advanced_backend/models/sync_record.dart';

part 'todo.g.dart';

/// Todo model for the backend.
///
/// Uses snake_case for JSON serialization.
@JsonSerializable(fieldRename: FieldRename.snake)
class Todo implements SyncRecord {
  Todo({
    required this.id,
    required this.userId,
    this.deviceId,
    required this.title,
    this.description,
    this.completed = false,
    this.priority = 3,
    this.dueDate,
    required this.updatedAt,
    this.deletedAt,
  });

  @override
  final String id;
  @override
  final String userId;
  @override
  final String? deviceId;
  final String title;
  final String? description;
  final bool completed;
  final int priority;
  final DateTime? dueDate;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;

  factory Todo.fromJson(Map<String, dynamic> json) => _$TodoFromJson(json);

  @override
  Map<String, dynamic> toJson() => _$TodoToJson(this);

  Todo copyWith({
    String? id,
    String? title,
    String? description,
    bool? completed,
    int? priority,
    DateTime? dueDate,
    DateTime? updatedAt,
    DateTime? deletedAt,
    String? deviceId,
  }) {
    return Todo(
      id: id ?? this.id,
      // Not a parameter: a copy never changes hands.
      userId: userId,
      deviceId: deviceId ?? this.deviceId,
      title: title ?? this.title,
      description: description ?? this.description,
      completed: completed ?? this.completed,
      priority: priority ?? this.priority,
      dueDate: dueDate ?? this.dueDate,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }
}
