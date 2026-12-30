import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/todos/cubit/todo_form_cubit.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/widgets/todo_stamps.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The todo form, in a sheet over the window: the fields of a
/// [TodoFormCubit], Cancel and Save. A save that works closes the sheet; one
/// that does not says why in the form, which stays usable.
///
/// Saving is a transient state ([AppPendingBuilder]): a save — a write to
/// the device's database — that ends within the design's delay closes the
/// sheet with Save as it was; one that lasts shows its progress in Save,
/// in place, and disables Cancel, for at least the design's minimum.
final class TodoFormSheet extends StatelessWidget {
  const new({super.key});

  static Future<void> _save(TodoFormCubit form) async {
    if (await form.save()) await DI.coordinator.pop();
  }

  /// Nothing while a save runs: it closes the sheet itself.
  static Future<void> _cancel(TodoFormCubit form) async {
    if (form.value.saving) return;
    form.cancel();
    await DI.coordinator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final form = context.read<TodoFormCubit>();
    final saving = context.select<TodoFormCubit, bool>(
      (form) => form.value.saving,
    );
    return AppPendingBuilder(
      pending: saving,
      builder: (context, saving) => AppSheetLayout(
        title: form.editing ? 'Edit todo' : 'New todo',
        subtitle: form.editing
            ? 'Saved here first, then sent whole — the fields you change '
                  'mark what is yours if another device changed it too.'
            : 'Saved on this device first, then sent.',
        body: const TodoFormFields(),
        actions: [
          TextButton(
            onPressed: saving ? null : () => unawaited(_cancel(form)),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving ? null : () => unawaited(_save(form)),
            child: AppButtonProgress(busy: saving, child: const Text('Save')),
          ),
        ],
      ),
    );
  }
}

/// The todo form's fields: the title (as long as the table stores it, and
/// not a character more), the description, the priority, the due date on a
/// calendar, and — for a todo that exists — done or not.
final class const TodoFormFields({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final form = context.read<TodoFormCubit>();
    return BlocSignalBuilder<TodoFormCubit, TodoFormState>(
      builder: (context, state) {
        final values = state.values;
        final due = values.dueDate;
        return Column(
          crossAxisAlignment: .stretch,
          children: [
            TextField(
              autofillHints: null,
              controller: form.title,
              autofocus: !form.editing,
              maxLength: Todo.maxTitleLength,
              maxLengthEnforcement: MaxLengthEnforcement.enforced,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Title',
                errorText: state.titleError,
              ),
              onSubmitted: (_) => unawaited(TodoFormSheet._save(form)),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            TextField(
              autofillHints: null,
              controller: form.description,
              minLines: 2,
              maxLines: 4,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                counterText: '',
              ),
            ),
            const SizedBox(height: AppTokens.spaceMd),
            Text('Priority', style: theme.textTheme.labelLarge),
            const SizedBox(height: AppTokens.spaceSm),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (var priority = 1; priority <= 5; priority++)
                  ButtonSegment(
                    value: priority,
                    label: Text('$priority'),
                    tooltip: PriorityStamp.describe(priority),
                  ),
              ],
              selected: {values.priority},
              onSelectionChanged: (selected) =>
                  form.setPriority(selected.single),
            ),
            const SizedBox(height: AppTokens.spaceXs),
            Text(
              '1 is the most urgent, 5 the least.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceMd),
            Text('Due date', style: theme.textTheme.labelLarge),
            const SizedBox(height: AppTokens.spaceSm),
            Wrap(
              spacing: AppTokens.spaceSm,
              runSpacing: AppTokens.spaceSm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (due == null)
                  Text('None', style: theme.textTheme.bodyMedium)
                else
                  DueDateStamp(due),
                OutlinedButton.icon(
                  onPressed: form.toggleCalendar,
                  icon: const Icon(LucideIcons.calendar),
                  label: Text(
                    state.calendarOpen ? 'Close the calendar' : 'Pick a date',
                  ),
                ),
                if (due != null)
                  TextButton(
                    onPressed: () => form.setDueDate(null),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            if (state.calendarOpen)
              CalendarDatePicker(
                initialDate: form.calendarDate,
                firstDate: form.firstDate,
                lastDate: form.lastDate,
                onDateChanged: form.setDueDate,
              ),
            if (form.editing) ...[
              const SizedBox(height: AppTokens.spaceSm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Done'),
                value: values.completed,
                onChanged: form.setCompleted,
              ),
            ],
            if (state.failure case final failure?) ...[
              const SizedBox(height: AppTokens.spaceMd),
              AppCallout(
                tone: AppTone.negative,
                title: 'That did not work',
                child: Text(failure),
              ),
            ],
          ],
        );
      },
    );
  }
}
