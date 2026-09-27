import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:search_engine/search_engine.dart';

import '../../search/app_search.dart';
import '../../search/search_lab_data.dart';
import '../../search/search_lab_runner.dart';

/// The buttons that fill the index, and what they are doing right now.
///
/// Offered in two places — above the search results and in the Search lab —
/// because the point of the sizes is to type a query straight afterwards and
/// feel the difference. Both drive the same [SearchLabRunner]; this widget
/// only draws it.
class LabGeneratorBar extends StatelessWidget {
  const LabGeneratorBar({this.dense = false, super.key});

  /// Whether to leave out the explanation, for the bar on the Search tab.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final runner = context.watch<SearchLabRunner>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!dense) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Generated rows: $labMixDescription. Every ${markerEvery}th '
              'item contains "$markerWord", so the hit count is known in '
              'advance. A hundred thousand takes minutes in a browser — the '
              'app stays usable, and Stop ends the run after the batch it is '
              'writing.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: runner.indexWhileWriting,
            onChanged: runner.isRunning
                ? null
                : (value) => runner.indexWhileWriting = value,
            title: Text(
              runner.indexWhileWriting
                  ? 'Indexing while the rows go in'
                  : 'Indexing paused until the rows are in',
              style: theme.textTheme.bodyMedium,
            ),
            subtitle: Text(
              'With it on, every batch sets off an indexing pass and a '
              'search finds the rows as they arrive. With it off, '
              'withoutIndexing() holds the engine back and the whole lot is '
              'indexed once at the end — faster, but nothing is findable '
              'until it is done.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final size in labBulkSizes)
              FilledButton.tonal(
                onPressed: runner.isRunning
                    ? null
                    : () => runner.generate(size),
                child: Text('+${_short(size)}'),
              ),
            OutlinedButton(
              onPressed: runner.isRunning ? null : runner.wipe,
              child: const Text('Wipe lab data'),
            ),
            if (runner.isRunning)
              TextButton(
                onPressed: runner.isStopping ? null : runner.stop,
                child: Text(runner.isStopping ? 'Stopping…' : 'Stop'),
              ),
          ],
        ),
        if (runner.isRunning) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: runner.progress,
            semanticsLabel: 'Writing rows',
          ),
        ],
        const SizedBox(height: 6),
        _Line(runner: runner),
      ],
    );
  }

  /// `100000` as `100k`, which is what the buttons have room for.
  static String _short(int size) => size >= 1000 ? '${size ~/ 1000}k' : '$size';
}

/// One line of state: what the run is doing, or what the index holds.
class _Line extends StatelessWidget {
  const _Line({required this.runner});

  final SearchLabRunner runner;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return StreamBuilder<IndexState>(
      stream: context.read<AppSearch>().watchIndexState(),
      builder: (context, snapshot) {
        final index = snapshot.data ?? const IndexState();
        final totals = runner.totals.entries
            .where((entry) => entry.value > 0)
            .map((entry) => '${entry.value} ${entry.key}')
            .join(' · ');

        return Text(
          [
            if (runner.isRunning)
              '${runner.written} of ${runner.target} items written'
            else
              ?runner.report,
            '${index.documents} documents indexed'
                '${index.isUpToDate ? '' : ', ${index.queued} queued'}'
                '${index.stuck == 0 ? '' : ', ${index.stuck} stuck'}',
            if (totals.isNotEmpty) 'Lab rows: $totals',
          ].join('  ·  '),
          style: theme.textTheme.bodySmall,
        );
      },
    );
  }
}
