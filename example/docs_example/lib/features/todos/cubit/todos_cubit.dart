import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The todo list: the user's todos as they change, and what the last
/// action on one of them came to.
@immutable
final class TodosState {
  const new({this.todos = const Loading(), this.message});

  final Loadable<List<Todo>> todos;

  /// How the last action went, when it needs saying — shown once by the
  /// list, then cleared.
  final Message? message;

  TodosState copyWith({Loadable<List<Todo>>? todos, Message? message}) =>
      TodosState(todos: todos ?? this.todos, message: message);

  @override
  bool operator ==(Object other) =>
      other is TodosState && other.todos == todos && other.message == message;

  @override
  int get hashCode => Object.hash(todos, message);
}

/// The todo list on screen: follows the user's todos in their database —
/// a change made here, pulled from the server or merged after a conflict
/// shows at once — and marks one done or not.
///
/// Every change goes to the database first and into the outbox in the same
/// transaction; nothing here waits for a server.
final class TodosCubit extends CubitSignal<TodosState> {
  new(this._todos)
    : super(
        initialState: const TodosState(),
        options: const SignalOptions(name: 'TodosCubit'),
      ) {
    _watch = _todos.watchAll().listen(
      (todos) => _emitTodos(Loaded(todos)),
      onError: (Object error) => _emitTodos(LoadFailed(error)),
    );
  }

  final TodoRepository _todos;
  late final StreamSubscription<List<Todo>> _watch;

  void _emitTodos(Loadable<List<Todo>> todos) {
    if (!isClosed) emit(TodosState(todos: todos, message: value.message));
  }

  /// Marks [todo] done, or not done: only that field changes.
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

  /// The list showed the message.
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
