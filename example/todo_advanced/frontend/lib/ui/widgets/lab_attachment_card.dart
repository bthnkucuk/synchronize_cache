import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../repositories/note_repository.dart';
import '../../services/lab_actions.dart';
import 'lab_card.dart';

/// The attachment experiments: the one place where indexing leaves the
/// device and has to survive somebody else's server.
class LabAttachmentCard extends StatelessWidget {
  const LabAttachmentCard({super.key});

  @override
  Widget build(BuildContext context) {
    return LabCard(
      title: 'A note with a document behind it',
      explanation:
          'Attaching stores a text on the server and points your newest '
          'note\'s attachment_url at it; the note learns the address at the '
          'next pull, and the engine downloads the text itself. The note has '
          'to have been synced — the server cannot attach anything to a note '
          'it has never seen. Arm a failure or a delay first: the note stays '
          'searchable by its title the whole time, the line above counts it '
          'under "waiting for their text", and a 503 costs it none of its '
          'retry budget.',
      children: [
        FilledButton.tonal(
          onPressed: () => _attach(context),
          child: const Text('Attach a text to the newest note'),
        ),
        OutlinedButton(
          onPressed: () => _act(
            context,
            () => context.read<LabActions>().failAttachments(requests: 2),
            'The next 2 downloads will fail with 503',
          ),
          child: const Text('Break the next 2 downloads'),
        ),
        OutlinedButton(
          onPressed: () => _act(
            context,
            () => context.read<LabActions>().delayAttachments(),
            'The next download will take 6 s',
          ),
          child: const Text('Make the next download slow'),
        ),
        TextButton(
          onPressed: () => _act(
            context,
            context.read<LabActions>().stopFailingAttachments,
            'Downloads work again',
          ),
          child: const Text('Disarm'),
        ),
      ],
    );
  }

  Future<void> _attach(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final actions = context.read<LabActions>();
    // The newest note rather than any of them: it is the one you just made,
    // and "attach something to that" is the only version of this that is
    // not a surprise.
    final notes = await context.read<NoteRepository>().watchAll().first;
    if (notes.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Add a note first, and sync it.')),
      );
      return;
    }

    if (!context.mounted) return;
    final note = notes.first;
    await _act(
      context,
      () => actions.attachToNote(
        note.id,
        text:
            'Transcript for ${note.title}. This text never travelled with the '
            'note: the sync only carried its address, and the search engine '
            'downloaded it. Search for "transcript" to find it.',
      ),
      'Attached to "${note.title}" — press Get changes, or wait for the live '
      'update, and then search for "transcript"',
    );
  }

  Future<void> _act(
    BuildContext context,
    Future<void> Function() action,
    String message,
  ) async {
    // Grabbed before awaiting: afterwards this element may be gone.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } on Object catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not do that: $error')),
      );
    }
  }
}
