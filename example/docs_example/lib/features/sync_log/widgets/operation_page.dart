import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One record of a run, told ([storyOf]): its verdict and its kind, what
/// happened in plain words, and a row per field — each side's value, what
/// it is now, who won and why — with a way to the record's own tab.
final class OperationPage extends StatelessWidget {
  const new({super.key, required this.run, required this.op});

  final SyncRun run;
  final SyncRunOperation op;

  /// The tone a story's verdict is printed in.
  static AppTone toneOf(StoryMood mood) => switch (mood) {
    StoryMood.good => AppTone.positive,
    StoryMood.info => AppTone.info,
    StoryMood.caution => AppTone.caution,
    StoryMood.conflict => AppTone.conflict,
    StoryMood.bad => AppTone.negative,
    StoryMood.quiet => AppTone.neutral,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final story = storyOf(op, run);
    final open = _openOf(op);
    final pull = op.direction == SyncOpDirection.pull;
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceSm,
            runSpacing: AppTokens.spaceSm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppStamp(
                story.verdict,
                tone: toneOf(story.mood),
                icon: pull
                    ? LucideIcons.cloudDownload
                    : LucideIcons.cloudUpload,
              ),
              AppStamp(nounOfKind(op.kind)),
              if (op.strategy case final strategy?)
                AppStamp(strategy.name, icon: LucideIcons.gitMerge),
            ],
          ),
          const SizedBox(height: AppTokens.spaceSm),
          Text(op.title ?? op.entityId, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.space2xs),
          Text(
            story.headline,
            style: theme.textTheme.titleSmall?.copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: AppTokens.spaceSm),
          for (final sentence in story.sentences)
            Padding(
              padding: const .only(bottom: AppTokens.spaceXs),
              child: Text(sentence, style: theme.textTheme.bodyMedium),
            ),
          if (story.fields.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceSm),
            AppSectionHeader(
              title: 'Field by field',
              count: story.fields.length,
              dense: true,
            ),
            for (final field in story.fields)
              FieldRow(field: field, pull: pull),
          ],
          if (open != null) ...[
            const SizedBox(height: AppTokens.spaceSm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => unawaited(_go(open.$2)),
                icon: const Icon(LucideIcons.arrowUpRight),
                label: Text(open.$1),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Where [op]'s record can be opened: its tab. A deleted one has none.
  static (String, DemoTab)? _openOf(SyncRunOperation op) {
    if (op.tombstone || op.isDelete || op.serverDeleted) return null;
    return switch (op.kind) {
      'todos' => ('Open the todo', TodoDetailRoute(id: op.entityId)),
      'notes' => ('Open the note', NoteDetailRoute(id: op.entityId)),
      _ => null,
    };
  }

  /// Closes the sheet, then opens [tab].
  static Future<void> _go(DemoTab tab) async {
    await DI.coordinator.pop();
    await DemoTabs.open(tab);
  }
}

/// One field of a record in a story: the name and who won on the first
/// line, each side's value and what it is now, and why.
final class FieldRow extends StatelessWidget {
  const new({super.key, required this.field, this.pull = false});

  final FieldStory field;

  /// Whether the record was pulled: the sides are "before" and "pulled".
  final bool pull;

  static (String, AppTone) winnerOf(FieldWinner winner) => switch (winner) {
    FieldWinner.yours => ('Yours', AppTone.accent),
    FieldWinner.theirs => ('Server', AppTone.info),
    FieldWinner.merged => ('Merged', AppTone.positive),
    FieldWinner.same => ('Same', AppTone.neutral),
    FieldWinner.arrived => ('Arrived', AppTone.info),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data;
    final (word, tone) = winnerOf(field.winner);
    final values = [
      if (field.here case final here?) '${pull ? 'before' : 'here'}: $here',
      if (field.server case final server?)
        '${pull ? 'pulled' : 'server'}: $server',
      if (field.result case final result?
          when !pull && result != field.here && result != field.server)
        'now: $result',
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.rule, width: AppTokens.hairline),
        ),
      ),
      child: Padding(
        padding: const .symmetric(vertical: AppTokens.spaceSm),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(field.name, style: theme.textTheme.labelLarge),
                ),
                const SizedBox(width: AppTokens.spaceSm),
                AppStamp(word, tone: tone),
              ],
            ),
            if (values.isNotEmpty) ...[
              const SizedBox(height: AppTokens.space2xs),
              Text(values.join('   '), style: data),
            ],
            const SizedBox(height: AppTokens.space2xs),
            Text(
              field.why,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
