import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// One line of the sync log: its level as an icon in the level's tone —
/// sky for what happened, orange for a warning, tomato for an error —
/// what happened, and when, to the second.
final class SyncLogRow extends StatelessWidget {
  const new({super.key, required this.entry, this.showDivider = true});

  final SyncLogEntry entry;
  final bool showDivider;

  /// The level's icon, tone and word.
  static (IconData, AppTone, String) levelOf(SyncLogLevel level) =>
      switch (level) {
        SyncLogLevel.info => (LucideIcons.info, AppTone.info, 'Info'),
        SyncLogLevel.warning => (
          LucideIcons.triangleAlert,
          AppTone.caution,
          'Warning',
        ),
        SyncLogLevel.error => (
          LucideIcons.octagonAlert,
          AppTone.negative,
          'Error',
        ),
      };

  /// [time] as the log prints it: `14:03:27`, the device's time.
  static String timeOf(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (icon, tone, word) = levelOf(entry.level);
    return AppListRow(
      dense: true,
      showDivider: showDivider,
      titleMaxLines: 6,
      leading: Icon(icon, color: colors.text(tone), semanticLabel: word),
      title: Text(entry.message),
      meta: Text(
        timeOf(entry.timestamp),
        style: AppTypography.of(context).data.copyWith(color: colors.inkMuted),
      ),
    );
  }
}
