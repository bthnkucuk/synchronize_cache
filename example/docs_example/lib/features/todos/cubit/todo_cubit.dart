import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// One todo, as it changes: `null` once there is none — never here, or
/// deleted.
@immutable
final class TodoState {
  const new({this.todo = const Loading(), this.message});

  final Loadable<Todo?> todo;

  /// How the last action went, when it needs saying.
  final Message? message;

  TodoState copyWith({Loadable<Todo?>? todo, Message? message}) =>
      TodoState(todo: todo ?? this.todo, message: message);

  @override
  bool operator ==(Object other) =>
      other is TodoState && other.todo == todo && other.message == message;

  @override
  int get hashCode => Object.hash(todo, message);
}

/// The todo of a tab — `/app/todos/:id` — as it changes here, in a pull,
/// or after a conflict; and the actions its page offers.
final class TodoCubit extends CubitSignal<TodoState> {
  new(this._todos, {required this.id})
    : super(
        initialState: const TodoState(),
        options: const SignalOptions(name: 'TodoCubit'),
      ) {
    _watch = _todos
        .watchById(id)
        .listen(
          (todo) => _emitTodo(
            Loaded(
              todo == null ||
                      todo.deletedAt != null ||
                      todo.deletedAtLocal != null
                  ? null
                  : todo,
            ),
          ),
          onError: (Object error) => _emitTodo(LoadFailed(error)),
        );
  }

  final TodoRepository _todos;
  final String id;
  late final StreamSubscription<Todo?> _watch;

  void _emitTodo(Loadable<Todo?> todo) {
    if (!isClosed) emit(TodoState(todo: todo, message: value.message));
  }

  /// Marks the todo done, or not done.
  Future<void> toggle(Todo todo) async {
    try {
      await _todos.toggleCompleted(todo);
    } on Object catch (error) {
      if (isClosed) return;
      emit(
        value.copyWith(
          message: ItemFailedMessage('Marking “${todo.title}”', error),
        ),
      );
    }
  }

  /// The page showed the message.
  void clearMessage() {
    if (value.message != null) emit(value.copyWith());
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_watch.cancel());
    await super.close();
  }
}
