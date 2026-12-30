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
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:docs_example/features/todos/cubit/todo_cubit.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/widgets/todo_stamps.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/todos/:id`: one todo, in a tab of its own in the demo's window —
/// opened from the list, closable, named after the todo as it changes.
final class TodoDetailRoute extends AppRoute
    with RequiresSignIn, DemoTab, DemoItemTab, RouteSeo {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  DemoSection get section => DemoSection.todos;

  @override
  IconData get tabIcon => LucideIcons.squareCheck;

  @override
  String get tabLabel => 'Todo';

  @override
  Stream<String?> watchLabel(Session session) =>
      session.todos.watchById(id).map((todo) => todo?.title);

  @override
  Uri get closeLocation =>
      appLocation(DemoRouteId.todoClose, pathParameters: {'id': id});

  @override
  Uri toUri() => appLocation(DemoRouteId.todo, pathParameters: {'id': id});

  @override
  String get title => 'Todo · Demo';

  @override
  String get description =>
      "A todo of the demo, read from the device's database and synced "
      'with the server: edit it offline, and its changes wait in the '
      'outbox.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      TodoDetailView(id: id);
}

/// One todo: done or not, what it says, how urgent it is and when it is
/// due, where it stands with the server — and the way to edit or delete it,
/// each a route over the window.
final class TodoDetailView extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<TodoCubit>(
      create: (_) => TodoCubit(session.todos, id: id),
      child: BlocSignalConsumer<TodoCubit, TodoState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<TodoCubit>().clearMessage();
        },
        builder: (context, state) => LoadableView<Todo?>(
          value: state.todo,
          label: 'Loading the todo',
          failed: (context, error) => AppEmptyState.error(
            title: 'Could not read this todo',
            message: '$error',
          ),
          loaded: (context, todo) => todo == null
              ? _Gone(key: const ValueKey<Symbol>(#gone), id: id)
              : _TodoPage(
                  key: const ValueKey<Symbol>(#todo),
                  todo: todo,
                  session: session,
                ),
        ),
      ),
    );
  }
}

/// A todo that is not on this device: never synced here, or deleted.
class _Gone extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      const DemoPageHeader(title: 'Todo', section: DemoSection.todos),
      Expanded(
        child: AppEmptyState(
          icon: LucideIcons.searchX,
          title: 'This todo is not on this device',
          message:
              'It was deleted, or it never reached this device. A sync '
              'brings what the server has.',
          action: OutlinedButton(
            onPressed: () => unawaited(DemoTabs.close(TodoDetailRoute(id: id))),
            child: const Text('Close tab'),
          ),
        ),
      ),
    ],
  );
}

class _TodoPage extends StatelessWidget {
  const new({super.key, required this.todo, required this.session});

  final Todo todo;
  final Session session;

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.day}/${local.month}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data;
    final description = todo.description;
    final coordinator = DI.coordinator;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        DemoPageHeader(
          title: todo.title,
          section: DemoSection.todos,
          actions: [
            AppIconButton(
              tooltip: 'Edit',
              icon: const Icon(LucideIcons.pencil),
              onPressed: () =>
                  unawaited(coordinator.push(TodoEditSheetRoute(id: todo.id))),
            ),
            AppIconButton(
              tooltip: 'Delete',
              icon: const Icon(LucideIcons.trash2),
              onPressed: () => unawaited(
                coordinator.push(TodoDeleteDialogRoute(id: todo.id)),
              ),
            ),
          ],
        ),
        Expanded(
          child: SuperListView(
            padding: const .fromLTRB(
              AppTokens.spaceMd,
              AppTokens.spaceSm,
              AppTokens.spaceMd,
              AppTokens.spaceLg,
            ),
            children: [
              AppListRow(
                leading: Checkbox(
                  value: todo.completed,
                  // Its name to a screen reader, which read it as an empty
                  // checkbox (QA 2026-09-28 F7): checked or not says the
                  // rest.
                  semanticLabel: 'Done',
                  onChanged: (_) =>
                      unawaited(context.read<TodoCubit>().toggle(todo)),
                ),
                title: Text(todo.completed ? 'Done' : 'Not done yet'),
                subtitle: const Text(
                  'Only this field changes: the rest cannot win a conflict '
                  'with old values.',
                ),
                onTap: () => unawaited(context.read<TodoCubit>().toggle(todo)),
              ),
              const SizedBox(height: AppTokens.spaceMd),
              Text(
                description == null || description.isEmpty
                    ? 'No description.'
                    : description,
                style: description == null || description.isEmpty
                    ? theme.textTheme.bodyLarge?.copyWith(
                        color: colors.inkMuted,
                      )
                    : theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: AppTokens.spaceMd),
              Wrap(
                spacing: AppTokens.spaceSm,
                runSpacing: AppTokens.spaceSm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SyncStateChip(
                    store: session.sync.itemStates,
                    kind: 'todos',
                    id: todo.id,
                    dense: false,
                  ),
                  PriorityStamp(todo.priority),
                  if (todo.dueDate case final due?) DueDateStamp(due),
                ],
              ),
              const SizedBox(height: AppTokens.spaceLg),
              Text('Last changed ${_time(todo.updatedAt)}', style: data),
              Text('id ${todo.id}', style: data),
              const SizedBox(height: AppTokens.spaceMd),
              const AppCallout(
                tone: AppTone.info,
                child: Text(
                  'An edit is saved on this device first and queued in the '
                  'same transaction; the chip says when the server has it.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
