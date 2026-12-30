import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/todos/cubit/todos_cubit.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/widgets/todo_row.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/todos`: the first section of the demo — the todo list.
final class TodosTab extends AppRoute with RequiresSignIn, DemoTab, RouteSeo {
  @override
  DemoSection get section => DemoSection.todos;

  @override
  Uri toUri() => appLocation(DemoRouteId.todos);

  @override
  String get title => 'Todos · Demo';

  @override
  String get description =>
      "The demo's todos: written to the device's database first, queued "
      'in the outbox, and synced with the server whenever it can be '
      'reached.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const TodosView();
}

/// The signed-in user's todos, as they change — a change made here, pulled
/// from the server or merged after a conflict shows at once — each with
/// where it stands with the server.
///
/// A row opens its todo in a tab of its own; its checkbox marks it done,
/// its bin asks before it deletes. "New todo" is a sheet over the window.
final class const TodosView({super.key}) extends StatelessWidget {
  /// Opens the sheet that makes a new todo.
  static void newTodo() => unawaited(DI.coordinator.push(TodoNewSheetRoute()));

  @override
  Widget build(BuildContext context) {
    final window = DeviceScope.of(context);
    final session = window.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<TodosCubit>(
      create: (_) => TodosCubit(session.todos),
      child: BlocSignalConsumer<TodosCubit, TodosState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<TodosCubit>().clearMessage();
        },
        builder: (context, state) => Stack(
          children: [
            // The list is read from the device's database: within the
            // design's delay it is simply there, and "No todos yet" is only
            // ever what the read found.
            Positioned.fill(
              child: LoadableView<List<Todo>>(
                value: state.todos,
                label: 'Loading the todos',
                failed: (context, error) => AppEmptyState.error(
                  title: 'Could not load the todos',
                  message: '$error',
                ),
                loaded: (context, todos) => todos.isEmpty
                    ? AppEmptyState(
                        key: const ValueKey<Symbol>(#empty),
                        icon: LucideIcons.listTodo,
                        title: 'No todos yet',
                        message:
                            'Add one: it is saved on this device first, and '
                            'sent to the server at the next sync.',
                        action: FilledButton.icon(
                          onPressed: newTodo,
                          icon: const Icon(LucideIcons.plus),
                          label: const Text('New todo'),
                        ),
                      )
                    : _TodoList(
                        key: const ValueKey<Symbol>(#list),
                        todos: todos,
                        session: session,
                      ),
              ),
            ),
            const PositionedDirectional(
              end: AppTokens.spaceMd,
              bottom: AppTokens.spaceMd,
              child: FloatingActionButton.extended(
                heroTag: null,
                onPressed: newTodo,
                icon: Icon(LucideIcons.plus),
                label: Text('New todo'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TodoList extends StatelessWidget {
  const new({super.key, required this.todos, required this.session});

  final List<Todo> todos;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final list = context.read<TodosCubit>();
    return SuperListView.builder(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceSm,
        AppTokens.spaceMd,
        // Room for the floating button over the last row.
        AppTokens.space2xl + AppTokens.spaceXl,
      ),
      itemCount: todos.length + 1,
      // A row keeps its element — its focus — as rows arrive above it.
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String>) return null;
        final index = todos.indexWhere((todo) => todo.id == key.value);
        return index < 0 ? null : index + 1;
      },
      itemBuilder: (context, index) {
        if (index == 0) {
          return AppSectionHeader(
            title: 'Todos',
            count: todos.length,
            dense: true,
          );
        }
        final todo = todos[index - 1];
        return TodoRow(
          key: ValueKey(todo.id),
          todo: todo,
          syncStates: session.sync.itemStates,
          onToggle: () => unawaited(list.toggle(todo)),
          onOpen: () => unawaited(DemoTabs.open(TodoDetailRoute(id: todo.id))),
          onDelete: () => unawaited(
            DI.coordinator.push(TodoDeleteDialogRoute(id: todo.id)),
          ),
        );
      },
    );
  }
}
