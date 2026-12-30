import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/widgets/todo_stamps.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One todo in the list: done or not, its title — struck through and muted
/// once done — its description, and under them where it stands with the
/// server, when it is due and how urgent it is. A tap opens it in a tab of
/// its own.
final class TodoRow extends StatelessWidget {
  const new({
    super.key,
    required this.todo,
    required this.syncStates,
    required this.onToggle,
    required this.onOpen,
    required this.onDelete,
  });

  final Todo todo;

  /// Where the chip reads the todo's sync state from.
  final ItemSyncStateStore syncStates;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final description = todo.description;
    return AppListRow(
      leading: Checkbox(
        value: todo.completed,
        onChanged: (_) => onToggle(),
        semanticLabel: todo.completed
            ? 'Mark “${todo.title}” not done'
            : 'Mark “${todo.title}” done',
      ),
      title: Text(
        todo.title,
        style: todo.completed
            ? theme.textTheme.titleMedium?.copyWith(
                decoration: TextDecoration.lineThrough,
                color: colors.inkMuted,
              )
            : null,
      ),
      subtitle: description == null || description.isEmpty
          ? null
          : Text(description),
      meta: Wrap(
        spacing: AppTokens.spaceSm,
        runSpacing: AppTokens.spaceXs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SyncStateChip(store: syncStates, kind: 'todos', id: todo.id),
          PriorityStamp(todo.priority),
          if (todo.dueDate case final due?) DueDateStamp(due),
        ],
      ),
      trailing: AppIconButton(
        tooltip: 'Delete',
        icon: const Icon(LucideIcons.trash2),
        onPressed: onDelete,
      ),
      onTap: onOpen,
    );
  }
}
