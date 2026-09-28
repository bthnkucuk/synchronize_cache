import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/notes/cubit/note_form_cubit.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;

/// The note form, in a sheet over the window: the title (as long as the
/// table stores it), the body, pinned or not; Cancel and Save. A save that
/// does not work says why in the form, which stays usable.
final class NoteFormSheet extends StatelessWidget {
  const new({super.key});

  static Future<void> _save(NoteFormCubit form) async {
    if (await form.save()) await DI.coordinator.pop();
  }

  static Future<void> _cancel(NoteFormCubit form) async {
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
          TextButton(
            onPressed: state.saving ? null : () => unawaited(_cancel(form)),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: state.saving ? null : () => unawaited(_save(form)),
            child: Text(state.saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
