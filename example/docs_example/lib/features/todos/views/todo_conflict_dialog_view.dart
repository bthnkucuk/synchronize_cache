import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/cubit/conflict_cubit.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/widgets/diff_viewer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/todos/:id/conflict`: the todo changed here and on another device,
/// and the sync waits for a decision — a dialog route over the window that
/// no tap outside and no back gesture closes: only an answer does.
///
/// The window opens it by itself when a conflict becomes the current one
/// and the demo is on screen (`DemoConflictCubit`). Its answers — the
/// server's version, this device's, or a merge — tell the session's
/// `ConflictHandler`, then close the dialog: the next conflict, if there is
/// one, is asked about once this dialog is gone, in a dialog of its own.
final class TodoConflictDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  String get dialogName => 'TodoConflictDialog';

  @override
  bool get dismissible => false;

  /// Opened by its URL, over the todo's tab.
  @override
  AppRoute get parent => TodoDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() =>
      appLocation(DemoRouteId.todoConflict, pathParameters: {'id': id});

  /// Answers the conflict with [answer], closes the dialog — and the sync
  /// panel it was asked over, whose run it answered (QA 2026-09-28 #6) —
  /// and says [how] it was settled.
  ///
  /// The answer comes first: while this dialog is open, the window does not
  /// ask about the next conflict, and once it is closed the conflict it
  /// asked about is no longer the current one — it is never asked twice.
  /// The next question, if there is one, waits for the two to close: they
  /// go in one step of the navigation ([StackedRoute.closeWith]).
  Future<void> settle(
    AppCoordinator coordinator,
    DemoWindow window,
    String title,
    String how,
    void Function(ConflictHandler conflicts) answer,
  ) async {
    final conflicts = window.session.value.session?.sync.conflicts;
    if (conflicts != null) answer(conflicts);
    await coordinator.module.windows.run(
      window,
      () => closeWith(
        coordinator,
        alsoClose: (below) => below is SyncPanelSheetRoute,
      ),
    );
    if (conflicts != null) {
      window.messages.send(ConflictSettledMessage(title, how: how));
    }
  }

  /// Closes the dialog without an answer — only when there is nothing to
  /// decide here.
  Future<void> leave(AppCoordinator coordinator) => coordinator.pop();

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final conflicts = DeviceScope.of(context)
        .session
        .value
        .session
        ?.sync
        .conflicts;
    if (conflicts == null) return const SizedBox.shrink();
    return BlocSignalProvider<ConflictCubit>(
      create: (_) => ConflictCubit(conflicts, id: id),
      child: TodoConflictView(route: this),
    );
  }
}

/// The two versions side by side, the fields that differ stamped; a merge
/// editor on request; and the answers. A deleted-here conflict asks one
/// question: delete anyway, or keep the other device's version. An edit of
/// a todo the other device deleted asks another: bring it back — as edited
/// here, or merged — or let it go.
final class TodoConflictView extends StatelessWidget {
  const new({super.key, required this.route});

  final TodoConflictDialogRoute route;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<ConflictCubit, ConflictViewState>(
        builder: (context, state) {
          final conflict = state.conflict;
          if (conflict == null) return _Nothing(route: route);
          if (conflict.isDelete) {
            return _DeleteConflict(route: route, conflict: conflict);
          }
          if (conflict.isServerDeleted) {
            return _DeletedThereConflict(
              route: route,
              state: state,
              conflict: conflict,
            );
          }
          return _EditConflict(route: route, state: state, conflict: conflict);
        },
      );
}

/// No conflict of this todo waits: decided already, or never there.
class _Nothing extends StatelessWidget {
  const new({required this.route});

  final TodoConflictDialogRoute route;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nothing to decide'),
    content: const Text(
      'This todo has no conflict waiting for you: it was settled, or it '
      'never had one on this device.',
    ),
    actions: [
      FilledButton(
        onPressed: () => unawaited(route.leave(DI.coordinator)),
        child: const Text('Close'),
      ),
    ],
  );
}

class _EditConflict extends StatelessWidget {
  const new({required this.route, required this.state, required this.conflict});

  final TodoConflictDialogRoute route;
  final ConflictViewState state;
  final ConflictInfo conflict;

  @override
  Widget build(BuildContext context) {
    final local = conflict.localTodo;
    final server = conflict.serverTodo;
    final merged = state.merged ?? local;
    final cubit = context.read<ConflictCubit>();
    final coordinator = DI.coordinator;
    final window = DeviceScope.read(context);
    return AlertDialog(
      scrollable: true,
      icon: const Icon(LucideIcons.gitMerge),
      title: const Text('Changed here and elsewhere'),
      // The merge editor opens under the versions: the dialog grows to it
      // over the design's duration instead of jumping.
      content: AppAnimatedBody(
        child: Column(
          crossAxisAlignment: .stretch,
          mainAxisSize: .min,
          children: [
            Text(
              '“${local.title}” was changed on this device and, meanwhile, '
              'on another one. Nothing is lost while you decide.',
            ),
            const SizedBox(height: AppTokens.spaceMd),
            DiffViewer(local: local, server: server),
            if (state.merging) ...[
              const SizedBox(height: AppTokens.spaceMd),
              MergeEditor(
                local: local,
                server: server,
                merged: merged,
                onChanged: cubit.pick,
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () => unawaited(
            route.settle(
              coordinator,
              window,
              server.title,
              "The other device's version was kept.",
              (conflicts) => conflicts.resolveWithServer(),
            ),
          ),
          icon: const Icon(LucideIcons.cloudDownload),
          label: const Text('Use server'),
        ),
        if (state.merging)
          FilledButton.icon(
            onPressed: () => unawaited(
              route.settle(
                coordinator,
                window,
                merged.title,
                'The merge goes out at this sync.',
                (conflicts) => conflicts.resolveWithMerged(merged),
              ),
            ),
            icon: const Icon(LucideIcons.check),
            label: const Text('Apply merge'),
          )
        else
          OutlinedButton.icon(
            onPressed: cubit.startMerge,
            icon: const Icon(LucideIcons.gitMerge),
            label: const Text('Merge'),
          ),
        if (!state.merging)
          FilledButton.icon(
            onPressed: () => unawaited(
              route.settle(
                coordinator,
                window,
                local.title,
                "This device's version goes out at this sync.",
                (conflicts) => conflicts.resolveWithLocal(),
              ),
            ),
            icon: const Icon(LucideIcons.smartphone),
            label: const Text('Use local'),
          ),
      ],
    );
  }
}

/// Edited here, deleted on another device: the todo is gone on the server,
/// with the fields it had when the other device deleted it. "Bring it back"
/// sends this device's version, which undoes the deletion; a merge brings
/// it back with the fields picked; "Let it go" keeps the deletion, and the
/// edit made here is dropped.
class _DeletedThereConflict extends StatelessWidget {
  const new({required this.route, required this.state, required this.conflict});

  final TodoConflictDialogRoute route;
  final ConflictViewState state;
  final ConflictInfo conflict;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final local = conflict.localTodo;
    final server = conflict.serverTodo;
    final merged = state.merged ?? local;
    final cubit = context.read<ConflictCubit>();
    final coordinator = DI.coordinator;
    final window = DeviceScope.read(context);
    return AlertDialog(
      scrollable: true,
      icon: const Icon(LucideIcons.triangleAlert),
      title: const Text('Edited here, deleted elsewhere'),
      content: AppAnimatedBody(
        child: Column(
          crossAxisAlignment: .stretch,
          mainAxisSize: .min,
          children: [
            Text(
              'You changed “${local.title}” on this device. Another device '
              'deleted it${_at(conflict.conflict.serverDeletedAt)} before '
              'your change got through. Bring it back with your change, or '
              'let it go.',
            ),
            const SizedBox(height: AppTokens.spaceMd),
            DiffViewer(
              local: local,
              server: server,
              serverLabel: 'When it was deleted',
            ),
            const SizedBox(height: AppTokens.spaceSmPlus),
            Text(
              'Nothing is lost while you decide — your change stays queued on '
              'this device.',
              style: theme.textTheme.bodySmall,
            ),
            if (state.merging) ...[
              const SizedBox(height: AppTokens.spaceMd),
              MergeEditor(
                local: local,
                server: server,
                merged: merged,
                onChanged: cubit.pick,
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () => unawaited(
            route.settle(
              coordinator,
              window,
              local.title,
              'It stays deleted; your change was dropped.',
              (conflicts) => conflicts.resolveWithServer(),
            ),
          ),
          icon: const Icon(LucideIcons.trash2),
          label: const Text('Let it go'),
        ),
        if (state.merging)
          FilledButton.icon(
            onPressed: () => unawaited(
              route.settle(
                coordinator,
                window,
                merged.title,
                'It comes back with the merge at this sync.',
                (conflicts) => conflicts.resolveWithMerged(merged),
              ),
            ),
            icon: const Icon(LucideIcons.check),
            label: const Text('Bring back the merge'),
          )
        else
          OutlinedButton.icon(
            onPressed: cubit.startMerge,
            icon: const Icon(LucideIcons.gitMerge),
            label: const Text('Merge'),
          ),
        if (!state.merging)
          FilledButton.icon(
            onPressed: () => unawaited(
              route.settle(
                coordinator,
                window,
                local.title,
                'It comes back with your version at this sync.',
                (conflicts) => conflicts.resolveWithLocal(),
              ),
            ),
            icon: const Icon(LucideIcons.undo2),
            label: const Text('Bring it back'),
          ),
      ],
    );
  }
}

/// ` at 14:03` — when the other device deleted it, as far as the server's
/// tombstone says; nothing when it does not.
String _at(DateTime? deletedAt) {
  if (deletedAt == null) return '';
  final local = deletedAt.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return ' at ${two(local.hour)}:${two(local.minute)}';
}

class _DeleteConflict extends StatelessWidget {
  const new({required this.route, required this.conflict});

  final TodoConflictDialogRoute route;
  final ConflictInfo conflict;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Todo server = conflict.serverTodo;
    final description = server.description;
    final coordinator = DI.coordinator;
    final window = DeviceScope.read(context);
    return AlertDialog(
      scrollable: true,
      icon: const Icon(LucideIcons.triangleAlert),
      title: const Text('Deleted here, changed elsewhere'),
      content: Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
        children: [
          Text(
            'You deleted “${server.title}” on this device. Another device '
            'changed it before your delete got through.',
          ),
          const SizedBox(height: AppTokens.spaceMd),
          AppCallout(
            title: 'What the other device has now',
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(server.title, style: theme.textTheme.titleSmall),
                if (description != null && description.isNotEmpty)
                  Text(description, style: theme.textTheme.bodySmall),
                Text(
                  'Priority ${server.priority}'
                  '${server.completed ? ' · done' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTokens.spaceSmPlus),
          Text(
            'Nothing is lost while you decide — the delete stays queued on '
            'this device.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () => unawaited(
            route.settle(
              coordinator,
              window,
              server.title,
              "The other device's version was kept; the delete was dropped.",
              (conflicts) => conflicts.resolveWithServer(),
            ),
          ),
          icon: const Icon(LucideIcons.undo2),
          label: const Text('Keep their version'),
        ),
        FilledButton.icon(
          style: AppButtonStyles.danger(context),
          onPressed: () => unawaited(
            route.settle(
              coordinator,
              window,
              server.title,
              'The delete goes out at this sync.',
              (conflicts) => conflicts.resolveWithLocal(),
            ),
          ),
          icon: const Icon(LucideIcons.trash2),
          label: const Text('Delete anyway'),
        ),
      ],
    );
  }
}
