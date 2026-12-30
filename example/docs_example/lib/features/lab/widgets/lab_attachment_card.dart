import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/widgets/lab_card.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The attachment experiments: the one place where indexing leaves the
/// device and has to survive somebody else's server. Its buttons are the
/// page's [LabCubit]'s.
final class const LabAttachmentCard({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalBuilder<LabCubit, LabState>(
    builder: (context, state) {
      final lab = context.read<LabCubit>();
      // A button shows its own work in place, and waits while another
      // one's runs — both only once they last ([AppBusyButton]).
      Widget button(
        Future<void> Function() action,
        String label, {
        bool filled = false,
        bool flat = false,
      }) => AppBusyButton(
        onPressed: action,
        blocked: state.busy,
        builder: (context, onPressed, busy) {
          final child = AppButtonProgress(busy: busy, child: Text(label));
          if (filled) {
            return FilledButton.tonal(onPressed: onPressed, child: child);
          }
          if (flat) return TextButton(onPressed: onPressed, child: child);
          return OutlinedButton(onPressed: onPressed, child: child);
        },
      );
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
          button(
            lab.attachToNewestNote,
            'Attach a text to the newest note',
            filled: true,
          ),
          button(lab.failAttachments, 'Break the next 2 downloads'),
          button(lab.delayAttachments, 'Make the next download slow'),
          button(lab.stopBreakingAttachments, 'Disarm', flat: true),
        ],
      );
    },
  );
}
