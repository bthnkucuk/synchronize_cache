import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:provider/provider.dart';

import '../../models/note.dart';
import '../../repositories/note_repository.dart';

/// Creates or edits a note.
class NoteEditScreen extends StatefulWidget {
  const NoteEditScreen({super.key, this.note});

  /// Note to edit. If null, creates a new note.
  final Note? note;

  @override
  State<NoteEditScreen> createState() => _NoteEditScreenState();
}

class _NoteEditScreenState extends State<NoteEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late bool _pinned;
  bool _isSaving = false;

  bool get _isEditing => widget.note != null;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.note?.title ?? '');
    _bodyController = TextEditingController(text: widget.note?.body ?? '');
    _pinned = widget.note?.pinned ?? false;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit note' : 'New note'),
        actions: [
          if (_isSaving)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.check),
              onPressed: _save,
              tooltip: 'Save',
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // As long as the local table stores it: typing stops at the
            // limit, and the counter shows how close it is.
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                border: OutlineInputBorder(),
              ),
              maxLength: Note.maxTitleLength,
              maxLengthEnforcement: MaxLengthEnforcement.enforced,
              textInputAction: TextInputAction.next,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'A note needs a title';
                }
                // The counter counts what you see; the database counts
                // UTF-16 code units, and an emoji is two or more of them.
                if (value.trim().length > Note.maxTitleLength) {
                  return 'Too long to store: ${Note.maxTitleLength} '
                      'characters at most, and an emoji counts as two or more';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _bodyController,
              decoration: const InputDecoration(
                labelText: 'Body',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
              minLines: 4,
              maxLines: 10,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _pinned,
              onChanged: (value) => setState(() => _pinned = value),
              title: const Text('Pinned'),
              subtitle: const Text('Pinned notes stay at the top of the list'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    final repo = context.read<NoteRepository>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final title = _titleController.text.trim();
    final body = _bodyController.text.trim();

    // A save that fails says so and gives the form back; without this the
    // button stayed a spinner for good and the error went nowhere.
    try {
      final note = widget.note;
      if (note == null) {
        await repo.create(
          title: title,
          body: body.isEmpty ? null : body,
          pinned: _pinned,
        );
      } else {
        // Everything the form shows; only what differs from the note it was
        // opened with goes into the row — see `NoteRepository.update`.
        await repo.update(
          note,
          title: title,
          body: Value(body.isEmpty ? null : body),
          pinned: _pinned,
        );
      }
      if (mounted) navigator.pop();
    } on Object catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Not saved: $error'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
