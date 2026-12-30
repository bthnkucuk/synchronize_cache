import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/todos/:id/delete`: "Delete this todo?" — a dialog route over the
/// window, from the list's bin or the todo's tab. It pops `true` when the
/// todo was deleted.
///
/// It deletes the todo itself, once it is closed: opened by its URL, nobody
/// waits for the answer. The todo's tab closes with it, and the window says
/// what happened.
final class TodoDeleteDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  String get dialogName => 'TodoDeleteDialog';

  /// Opened by its URL, over the todo's tab.
  @override
  AppRoute get parent => TodoDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() =>
      appLocation(DemoRouteId.todoDelete, pathParameters: {'id': id});

  /// Closes the dialog, then deletes the todo here — the server hears of it
  /// at the next sync — and closes its tab.
  Future<void> confirm(AppCoordinator coordinator, DemoWindow window) async {
    final todos = window.session.value.session?.todos;
    await coordinator.module.windows.run(window, () => coordinator.pop(true));
    final todo = await todos?.getById(id);
    if (todos == null || todo == null) return;
    try {
      await todos.delete(todo);
    } on Object catch (error) {
      window.messages.send(
        ItemFailedMessage('Deleting “${todo.title}”', error),
      );
      return;
    }
    final tab = TodoDetailRoute(id: id);
    window.drafts.discard(tab.tabId);
    await DemoTabs.closeNow(tab, window: window);
    window.messages.send(ItemDeletedMessage(todo.title));
  }

  /// Closes the dialog: the todo stays.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      TodoDeleteDialogView(route: this);
}

/// What deleting does, and the choice: the way back, then the danger.
final class TodoDeleteDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final TodoDeleteDialogRoute route;

  @override
  Widget build(BuildContext context) {
    final todos = DeviceScope.of(context).session.value.session?.todos;
    return StreamBuilder(
      stream: todos?.watchById(route.id),
      builder: (context, snapshot) {
        final title = snapshot.data?.title;
        return AlertDialog(
          title: Text(title == null ? 'Delete this todo?' : 'Delete “$title”?'),
          content: const Text(
            'It is deleted on this device at once, and on the server at the '
            'next sync. Another device keeps it until it pulls.',
          ),
          actions: [
            TextButton(
              onPressed: () => unawaited(route.cancel(DI.coordinator)),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: AppButtonStyles.danger(context),
              onPressed: () => unawaited(
                route.confirm(DI.coordinator, DeviceScope.read(context)),
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }
}
