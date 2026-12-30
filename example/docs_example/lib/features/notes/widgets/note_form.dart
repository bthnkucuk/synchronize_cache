import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/notes/cubit/note_form_cubit.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:material_ui/material_ui.dart';

/// The note form, in a sheet over the window: the title (as long as the
/// table stores it), the body, pinned or not; Cancel and Save. A save that
/// does not work says why in the form, which stays usable.
///
/// Saving is a transient state, as in the todo form ([AppPendingBuilder]):
/// a save that lasts the design's delay shows its progress in Save, in
/// place.
final class NoteFormSheet extends StatelessWidget {
  const new({super.key});

  static Future<void> _save(NoteFormCubit form) async {
    if (await form.save()) await DI.coordinator.pop();
  }

  /// Nothing while a save runs: it closes the sheet itself.
  static Future<void> _cancel(NoteFormCubit form) async {
    if (form.value.saving) return;
    form.cancel();
    await DI.coordinator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final form = context.read<NoteFormCubit>();
    return BlocSignalBuilder<NoteFormCubit, NoteFormState>(
      builder: (context, state) => AppSheetLayout(
        title: form.editing ? 'Edit note' : 'New note',
        subtitle: 'Notes merge by themselves when two devices change one.',
        body: Column(
          crossAxisAlignment: .stretch,
          children: [
            TextField(
              autofillHints: null,
              controller: form.title,
              autofocus: !form.editing,
              maxLength: Note.maxTitleLength,
              maxLengthEnforcement: MaxLengthEnforcement.enforced,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Title',
                errorText: state.titleError,
              ),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            TextField(
              autofillHints: null,
              controller: form.body,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                labelText: 'Body',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: state.values.pinned,
              onChanged: form.setPinned,
              title: const Text('Pinned'),
              subtitle: const Text('Pinned notes stay at the top of the list.'),
            ),
            if (state.failure case final failure?) ...[
              const SizedBox(height: AppTokens.spaceMd),
              AppCallout(
                tone: AppTone.negative,
                title: 'That did not work',
                child: Text(failure),
              ),
            ],
          ],
        ),
        actions: [
          AppPendingBuilder(
            pending: state.saving,
            builder: (context, saving) => TextButton(
              onPressed: saving ? null : () => unawaited(_cancel(form)),
              child: const Text('Cancel'),
            ),
          ),
          AppPendingBuilder(
            pending: state.saving,
            builder: (context, saving) => FilledButton(
              onPressed: saving ? null : () => unawaited(_save(form)),
              child: AppButtonProgress(busy: saving, child: const Text('Save')),
            ),
          ),
        ],
      ),
    );
  }
}
