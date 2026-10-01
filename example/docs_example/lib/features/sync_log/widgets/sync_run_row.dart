import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart'
    show SyncService;
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// One run of the sync log: what started it, as its icon and its name,
/// what it moved, when it ran and how long it took — a tap opens its
/// sheet, a page per record it touched.
final class SyncRunRow extends StatelessWidget {
  const new({
    super.key,
    required this.run,
    required this.onTap,
    this.showDivider = true,
  });

  final SyncRun run;
  final VoidCallback onTap;
  final bool showDivider;

  /// What started [run], as an icon: the catch-ups by their cause — their
  /// trigger is the automatic sync's — the others by their trigger.
  static IconData iconOf(SyncRun run) => switch ((run.what, run.trigger)) {
    (SyncService.backOnScreenRun, _) => LucideIcons.monitorUp,
    (SyncService.networkBackRun, _) => LucideIcons.wifi,
    (_, SyncTrigger.manual) when run.fullResync != null =>
      LucideIcons.rotateCcw,
    (_, SyncTrigger.manual) when run.push && run.pull => LucideIcons.refreshCw,
    (_, SyncTrigger.manual) when run.push => LucideIcons.cloudUpload,
    (_, SyncTrigger.manual) => LucideIcons.cloudDownload,
    (_, SyncTrigger.auto) => LucideIcons.timer,
    (_, SyncTrigger.enqueue) => LucideIcons.pencilLine,
    (_, SyncTrigger.wake) => LucideIcons.zap,
    (_, SyncTrigger.retry) => LucideIcons.rotateCw,
  };

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data
        .copyWith(color: colors.inkMuted);
    final counts = run.counts;
    return AppListRow(
      dense: true,
      showDivider: showDivider,
      onTap: onTap,
      // A picture of the title beside it: read, the row said its kind twice
      // (QA round 6, N45).
      leading: Icon(
        iconOf(run),
        color: colors.text(run.failed ? AppTone.negative : AppTone.info),
      ),
      title: Text(runTitle(run)),
      subtitle: Text(runCounts(run)),
      meta: Wrap(
        spacing: AppTokens.spaceSm,
        runSpacing: AppTokens.spaceXs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(clockTime(run.startedAt), style: data),
          AppSettled<bool>(
            value: run.running,
            isPending: (running) => running,
            builder: (context, running) => running
                ? const AppLoadingStamp('Running')
                : Text(runTook(run) ?? '', style: data),
          ),
          if (run.failed) const AppStamp('Failed', tone: AppTone.negative),
          if (counts.conflicts > 0)
            AppStamp(
              counted(counts.conflicts, 'conflict'),
              tone: AppTone.conflict,
            ),
        ],
      ),
      trailing: const Icon(LucideIcons.chevronRight),
    );
  }
}
