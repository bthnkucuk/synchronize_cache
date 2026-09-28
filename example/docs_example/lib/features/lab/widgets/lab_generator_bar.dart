import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/index_state_cubit.dart';
import 'package:docs_example/features/lab/cubit/search_lab_runner.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:search_engine/search_engine.dart';

/// The buttons that fill the index, and what they are doing right now.
///
/// Offered in two places — over the search results and in the Search lab —
/// because the point of the sizes is to type a query straight afterwards
/// and feel the difference. Both drive the session's one
/// [SearchLabRunner]; this widget only draws it.
final class LabGeneratorBar extends StatelessWidget {
  const new({super.key, required this.session, this.dense = false});

  final Session session;

  /// Whether to leave out the explanation and the switch, for the bar on
  /// the search tab.
  final bool dense;

  /// `100000` as `100k`, which is what the buttons have room for.
  static String sizeLabel(int size) =>
      size >= 1000 ? '+${size ~/ 1000}k' : '+$size';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final runner = session.labRunner;
    return BlocSignalProvider<IndexStateCubit>(
      create: (_) {
        // What the lab holds, read once the bar is first shown.
        unawaited(runner.refresh());
        return IndexStateCubit(session.search);
      },
      child: BlocSignalBuilder<SearchLabRunner, SearchLabRun>(
        bloc: runner,
        builder: (context, run) => Column(
          crossAxisAlignment: .stretch,
          children: [
            if (!dense) ...[
              Text(
                'Generated rows: $labMixDescription. Every ${markerEvery}th '
                'item contains "$markerWord", so the hit count is known in '
                'advance. A hundred thousand takes minutes in a browser — '
                'the app stays usable, and Stop ends the run after the '
                'batch it is writing.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.inkMuted,
                ),
              ),
              // A list tile inks on the nearest Material: its own, over
              // the card.
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  contentPadding: .zero,
                  value: run.indexWhileWriting,
                  onChanged: run.running
                      ? null
                      : (enabled) =>
                            runner.setIndexWhileWriting(enabled: enabled),
                  title: Text(
                    run.indexWhileWriting
                        ? 'Indexing while the rows go in'
                        : 'Indexing paused until the rows are in',
                  ),
                  subtitle: const Text(
                    'On, every batch sets off an indexing pass and a search '
                    'finds the rows as they arrive. Off, withoutIndexing() '
                    'holds the engine back and the whole lot is indexed once '
                    'at the end — faster, but nothing is findable until it is '
                    'done.',
                  ),
                ),
              ),
            ],
            Wrap(
              spacing: AppTokens.spaceSm,
              runSpacing: AppTokens.spaceSm,
              crossAxisAlignment: .center,
              children: [
                for (final size in labBulkSizes)
                  FilledButton.tonal(
                    onPressed: run.running
                        ? null
                        : () => unawaited(runner.generate(size)),
                    child: Text(sizeLabel(size)),
                  ),
                OutlinedButton.icon(
                  onPressed: run.running
                      ? null
                      : () => unawaited(runner.wipe()),
                  icon: const Icon(LucideIcons.eraser),
                  label: const Text('Wipe lab data'),
                ),
                if (run.running)
                  TextButton(
                    onPressed: run.stopping ? null : runner.stop,
                    child: Text(run.stopping ? 'Stopping…' : 'Stop'),
                  ),
              ],
            ),
            if (run.running) ...[
              const SizedBox(height: AppTokens.spaceSm),
              LinearProgressIndicator(
                value: run.progress,
                semanticsLabel: 'Writing rows',
              ),
            ],
            const SizedBox(height: AppTokens.spaceXs),
            _Line(run: run),
          ],
        ),
      ),
    );
  }
}

/// One line of state: what the run is doing, or what the index holds.
class _Line extends StatelessWidget {
  const new({required this.run});

  final SearchLabRun run;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final index = context.value<IndexStateCubit, IndexState>();
    // The kinds are the tables' names, `articles` — a row is an `article`.
    final totals = [
      for (final MapEntry(key: kind, value: count) in run.totals.entries)
        if (count > 0)
          counted(
            count,
            kind.endsWith('s') ? kind.substring(0, kind.length - 1) : kind,
            many: kind,
          ),
    ].join(' · ');
    return Text(
      [
        if (run.running)
          '${groupDigits(run.written)} of ${counted(run.target, 'item')} '
              'written'
        else
          ?run.report,
        '${counted(index.documents, 'document')} indexed'
            '${index.isUpToDate ? '' : ', ${groupDigits(index.queued)} queued'}'
            '${index.stuck == 0 ? '' : ', ${index.stuck} stuck'}'
            '${index.contentPending == 0 ? '' : ', ${index.contentPending} waiting for their text'}',
        if (totals.isNotEmpty) 'Lab rows: $totals',
      ].join('  ·  '),
      style: AppTypography.of(context).data.copyWith(color: colors.ink),
    );
  }
}
