import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/todos/cubit/todo_cubit.dart';
import 'package:docs_example/features/todos/cubit/todo_form_cubit.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/widgets/todo_form.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/todos/:id/edit`: the edit of a todo — a sheet over the demo's
/// window, from the todo's tab.
///
/// What is typed is the tab's draft until it is saved or cancelled: close
/// the sheet any other way and the tab keeps the edits, marked, and the
/// sheet opens on them again.
final class TodoEditSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  String get sheetName => 'TodoEditSheet';

  /// Opened by its URL, over the todo's tab.
  @override
  AppRoute get parent => TodoDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.todoEdit, pathParameters: {'id': id});

  /// What the sheet says when the todo is gone.
  static final Widget _gone = AppSheetLayout(
    key: const ValueKey<Symbol>(#gone),
    title: 'Edit todo',
    body: const Text(
      'This todo is not on this device any more: it was deleted, here or '
      'elsewhere.',
    ),
    actions: [
      FilledButton(
        onPressed: () => unawaited(DI.coordinator.pop()),
        child: const Text('Close'),
      ),
    ],
  );

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final window = DeviceScope.of(context);
    final session = window.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<TodoCubit>(
      create: (_) => TodoCubit(session.todos, id: id),
      child: BlocSignalBuilder<TodoCubit, TodoState>(
        builder: (context, state) => LoadableView<Todo?>(
          value: state.todo,
          label: 'Loading the todo',
          loaded: (context, todo) => todo == null
              ? _gone
              : BlocSignalProvider<TodoFormCubit>(
                  key: ValueKey(id),
                  // Made once, with the todo as it was when the sheet
                  // opened: what another device changes meanwhile is not
                  // typed over.
                  create: (_) => TodoFormCubit(
                    todos: session.todos,
                    todo: todo,
                    drafts: window.drafts,
                    tabId: TodoDetailRoute(id: id).tabId,
                  ),
                  child: const TodoFormSheet(),
                ),
          failed: (context, _) => _gone,
        ),
      ),
    );
  }
}
