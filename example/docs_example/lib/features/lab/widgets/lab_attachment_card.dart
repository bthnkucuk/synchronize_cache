import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/widgets/lab_card.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// The attachment experiments: the one place where indexing leaves the
/// device and has to survive somebody else's server. Its buttons are the
/// page's [LabCubit]'s.
final class const LabAttachmentCard({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalBuilder<LabCubit, LabState>(
    builder: (context, state) {
      final lab = context.read<LabCubit>();
      void act(Future<void> Function() action) => unawaited(action());
      final idle = !state.busy;
      return LabCard(
        title: 'A note with a document behind it',
        explanation:
            'Attaching stores a text on the server and points your '
            'newest note\'s attachment_url at it; the note learns the '
            'address at the next pull, and the engine downloads the text '
            'itself. The note has to have been synced — the server '
            'cannot attach anything to a note it has never seen. Arm a '
            'failure or a delay first: the note stays searchable by its '
            'title the whole time, the index line counts it as waiting '
            'for its text, and a 503 costs it none of its retry budget.',
        children: [
          if (state.armed.breaksAttachments)
            const AppStamp(
              'Armed',
              tone: AppTone.negative,
              icon: LucideIcons.zap,
            ),
          FilledButton.tonal(
            onPressed: idle ? () => act(lab.attachToNewestNote) : null,
            child: const Text('Attach a text to the newest note'),
          ),
          OutlinedButton(
            onPressed: idle ? () => act(lab.failAttachments) : null,
            child: const Text('Break the next 2 downloads'),
          ),
          OutlinedButton(
            onPressed: idle ? () => act(lab.delayAttachments) : null,
            child: const Text('Make the next download slow'),
          ),
          TextButton(
            onPressed: idle ? () => act(lab.stopBreakingAttachments) : null,
            child: const Text('Disarm'),
          ),
        ],
      );
    },
  );
}
