import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// One note in the list: its title, the start of its body, where it stands
/// with the server, whether a document is attached; a pin and a bin. A tap
/// opens it in a tab of its own.
final class NoteRow extends StatelessWidget {
  const new({
    super.key,
    required this.note,
    required this.syncStates,
    required this.onTogglePinned,
    required this.onOpen,
    required this.onDelete,
  });

  final Note note;
  final ItemSyncStateStore syncStates;
  final VoidCallback onTogglePinned;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final body = note.body;
    return AppListRow(
      leading: Icon(note.pinned ? LucideIcons.pin : LucideIcons.stickyNote),
      title: Text(note.title),
      subtitle: body == null || body.isEmpty ? null : Text(body),
      meta: Wrap(
        spacing: AppTokens.spaceSm,
        runSpacing: AppTokens.spaceXs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SyncStateChip(store: syncStates, kind: 'notes', id: note.id),
          if (note.pinned) const AppStamp('Pinned', tone: AppTone.accent),
          if (note.attachmentUrl != null)
            const AppStamp('Attachment', icon: LucideIcons.paperclip),
        ],
      ),
      trailing: Row(
        mainAxisSize: .min,
        children: [
          AppIconButton(
            tooltip: note.pinned ? 'Unpin' : 'Pin',
            icon: Icon(note.pinned ? LucideIcons.pinOff : LucideIcons.pin),
            onPressed: onTogglePinned,
          ),
          AppIconButton(
            tooltip: 'Delete',
            icon: const Icon(LucideIcons.trash2),
            onPressed: onDelete,
          ),
        ],
      ),
      onTap: onOpen,
    );
  }
}
