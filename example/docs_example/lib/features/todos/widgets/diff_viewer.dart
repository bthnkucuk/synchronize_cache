import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/widgets/todo_stamps.dart';
import 'package:drift/drift.dart' show Value;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One field of a todo, and how each side has it — the diff's rows and the
/// merge editor's pairs.
@immutable
final class TodoField {
  const new(this.label, this.read, this.write);

  final String label;

  /// The field of a todo, as words.
  final String Function(Todo todo) read;

  /// [todo] with the field taken from [from].
  final Todo Function(Todo todo, Todo from) write;

  /// Whether [a] and [b] have it the same.
  bool same(Todo a, Todo b) => read(a) == read(b);

  static String _date(DateTime? date) =>
      date == null ? '(none)' : DueDateStamp.format(date);

  /// The fields of a todo a conflict can be about, in the form's order.
  static final all = [
    TodoField(
      'Title',
      (t) => t.title,
      (t, from) => t.copyWith(title: from.title),
    ),
    TodoField(
      'Description',
      (t) => t.description ?? '(empty)',
      (t, from) => t.copyWith(description: Value(from.description)),
    ),
    TodoField(
      'Done',
      (t) => t.completed ? 'Yes' : 'No',
      (t, from) => t.copyWith(completed: from.completed),
    ),
    TodoField(
      'Priority',
      (t) => PriorityStamp.describe(t.priority),
      (t, from) => t.copyWith(priority: from.priority),
    ),
    TodoField(
      'Due date',
      (t) => _date(t.dueDate),
      (t, from) => t.copyWith(dueDate: Value(from.dueDate)),
    ),
  ];
}

/// The two versions of a todo side by side — this device's and the
/// server's — a changed field stamped CHANGED.
final class DiffViewer extends StatelessWidget {
  const new({
    super.key,
    required this.local,
    required this.server,
    this.serverLabel = 'The server',
  });

  final Todo local;
  final Todo server;

  /// What the server's column is called: "The server", or — for a todo the
  /// other device deleted — what it held when it was deleted.
  final String serverLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    Widget side(IconData icon, String label) => Row(
      children: [
        Icon(icon, size: AppTokens.iconSm),
        const SizedBox(width: AppTokens.spaceXs),
        Flexible(
          child: Text(
            label,
            style: theme.textTheme.titleSmall,
            overflow: .ellipsis,
          ),
        ),
      ],
    );
    return AppCard(
      raised: false,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Container(
            color: colors.wash,
            padding: const .all(AppTokens.spaceSmPlus),
            child: Row(
              children: [
                Expanded(child: side(LucideIcons.smartphone, 'This device')),
                const SizedBox(width: AppTokens.spaceSm),
                Expanded(child: side(LucideIcons.cloud, serverLabel)),
              ],
            ),
          ),
          for (final field in TodoField.all)
            _DiffRow(
              key: ValueKey(field.label),
              field: field,
              local: local,
              server: server,
            ),
        ],
      ),
    );
  }
}

class _DiffRow extends StatelessWidget {
  const new({
    super.key,
    required this.field,
    required this.local,
    required this.server,
  });

  final TodoField field;
  final Todo local;
  final Todo server;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final changed = !field.same(local, server);
    final value = changed
        ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)
        : theme.textTheme.bodyMedium;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.rule, width: AppTokens.hairline),
        ),
      ),
      child: Padding(
        padding: const .all(AppTokens.spaceSmPlus),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Row(
              children: [
                Text(field.label, style: theme.textTheme.labelMedium),
                if (changed) ...[
                  const SizedBox(width: AppTokens.spaceSm),
                  const AppStamp('Changed', tone: AppTone.caution),
                ],
              ],
            ),
            const SizedBox(height: AppTokens.spaceXs),
            Row(
              crossAxisAlignment: .start,
              children: [
                Expanded(child: Text(field.read(local), style: value)),
                const SizedBox(width: AppTokens.spaceSm),
                Expanded(child: Text(field.read(server), style: value)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The merge editor: for every field the two sides disagree on, a pair of
/// choices — LOCAL, SERVER — the picked one marked.
final class MergeEditor extends StatelessWidget {
  const new({
    super.key,
    required this.local,
    required this.server,
    required this.merged,
    required this.onChanged,
  });

  final Todo local;
  final Todo server;
  final Todo merged;
  final ValueChanged<Todo> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final differing = [
      for (final field in TodoField.all)
        if (!field.same(local, server)) field,
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Text('Merge', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXs),
        Text(
          'Pick which value each field keeps.',
          style: theme.textTheme.bodySmall,
        ),
        for (final field in differing) ...[
          const SizedBox(height: AppTokens.spaceSmPlus),
          Text(field.label, style: theme.textTheme.labelLarge),
          const SizedBox(height: AppTokens.spaceXs),
          Row(
            crossAxisAlignment: .start,
            children: [
              for (final (side, version) in [
                ('Local', local),
                ('Server', server),
              ])
                Expanded(
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      end: side == 'Local' ? AppTokens.spaceSm : 0,
                    ),
                    child: AppChoiceCard(
                      key: ValueKey('${field.label}:$side'),
                      label: side,
                      value: field.read(version),
                      selected: field.read(merged) == field.read(version),
                      onTap: () => onChanged(field.write(merged, version)),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
