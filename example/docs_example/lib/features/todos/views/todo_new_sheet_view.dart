import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/todos/cubit/todo_form_cubit.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:docs_example/features/todos/widgets/todo_form.dart';
import 'package:flutter/widgets.dart';

/// `/app/todos/new`: a new todo — a sheet over the demo's window, from the
/// list's "New todo" or the tab strip's "+".
final class TodoNewSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'TodoNewSheet';

  /// Opened by its URL, over the todo list.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.todoNew);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<TodoFormCubit>(
      create: (_) => TodoFormCubit(todos: session.todos),
      child: const TodoFormSheet(),
    );
  }
}
