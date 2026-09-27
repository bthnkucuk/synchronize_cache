import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:search_engine/search_engine.dart';

import '../../database/database.dart';
import '../../scenarios/search_scenarios.dart';
import '../../search/app_search.dart';
import '../../search/search_lab_data.dart';
import '../../search/search_lab_runner.dart';
import '../widgets/lab_attachment_card.dart';
import '../widgets/lab_card.dart';
import '../widgets/lab_generator_bar.dart';
import '../widgets/lab_new_item_card.dart';
import '../widgets/lab_stuck_card.dart';
import 'scenarios_screen.dart';

/// Where you can feel what the index does.
///
/// The todo list will never hold a hundred thousand rows, so this screen
/// writes them: local-only articles, quotes and messages, generated from a
/// seed so that a word like "$markerWord" has a hit count you can predict.
/// Everything it shows is measured on this device, in this browser — insert
/// time, indexing time, documents per second, and on the Search tab the query
/// time in milliseconds.
///
/// The numbers about indexing are not measured here at all: they come from
/// `SearchEngine.events` and `watchIndexState()`, which is what any app would
/// use for a progress bar.
class SearchLabScreen extends StatefulWidget {
  const SearchLabScreen({super.key});

  @override
  State<SearchLabScreen> createState() => _SearchLabScreenState();
}

class _SearchLabScreenState extends State<SearchLabScreen> {
  StreamSubscription<SearchEvent>? _subscription;

  /// The last batch the engine reported, for the bar.
  IndexingProgress? _indexing;

  /// What the last pass did, in words.
  String? _lastPass;

  /// The last document the engine could not index.
  String? _lastFailure;

  @override
  void initState() {
    super.initState();
    _subscription = context.read<AppSearch>().events.listen(_onEvent);
    unawaited(context.read<SearchLabRunner>().refresh());
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _onEvent(SearchEvent event) {
    if (!mounted) return;
    switch (event) {
      case IndexingProgress():
        setState(() => _indexing = event);
      case IndexingCompleted(:final stats, :final took):
        setState(() {
          _indexing = null;
          _lastPass =
              'Last pass: ${stats.indexed} indexed, ${stats.removed} removed, '
              '${stats.failed} failed in ${took.inMilliseconds} ms.';
        });
      case DocumentFailedEvent(:final kind, :final id, :final stage):
        setState(
          () => _lastFailure =
              'Last failure: $kind/$id at the ${stage.name} stage, '
              '${event.isEnvironmental ? 'for reasons it is not to blame for' : 'because of the row itself'}'
              '${event.willRetry ? ' — it will be tried again.' : ' — it is stuck now.'}',
        );
      case IndexingFailuresSuppressed(:final suppressed):
        setState(
          () => _lastFailure =
              '$suppressed further failures of this pass were not reported '
              'one by one.',
        );
      case RebuildStarted(:final kinds, :final reason):
        setState(
          () => _lastPass = 'Rebuilding ${kinds.join(', ')} (${reason.name})…',
        );
      case IndexingStarted() || IndexingErrorEvent():
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final runner = context.watch<SearchLabRunner>();

    return Scaffold(
      appBar: AppBar(title: const Text('Search lab')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'These rows live on this device only — no server, no outbox, no '
            'sync. They are indexed exactly like todos and notes, which is '
            'the point: searching has nothing to do with syncing.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ScenariosScreen(
                  title: 'Search scenarios',
                  scenarios: searchScenarios,
                  wipe: wipeSearchScenarioDatabase,
                ),
              ),
            ),
            icon: const Icon(Icons.playlist_add_check),
            label: const Text('Automated search scenarios'),
          ),
          const SizedBox(height: 12),
          _LastRebuild(rebuild: context.read<AppSearch>().lastRebuild),
          const Divider(height: 28),

          const LabCard(
            title: 'Fill the index',
            explanation:
                'The same buttons sit above the search results, so you can '
                'add rows and search them without leaving the screen.',
            children: [
              SizedBox(width: double.infinity, child: LabGeneratorBar()),
            ],
          ),

          if (_indexing case final progress?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: progress.progress,
                    semanticsLabel: 'Indexing',
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Indexing ${progress.done} of ${progress.total} documents',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          for (final line in [_lastPass, _lastFailure])
            if (line != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(line, style: theme.textTheme.bodySmall),
              ),

          LabNewItemCard(
            enabled: !runner.isRunning,
            data: SearchLabData(context.read<AppDatabase>()),
            search: context.read<AppSearch>(),
          ),

          LabCard(
            title: 'Repair and tidy the index',
            explanation:
                'Rebuilding keeps the rows and throws only the documents '
                'away — what you do when an index has gone wrong without '
                'changing SearchConfig.indexVersion for everybody. It builds '
                'the new documents beside the live ones and swaps them, so '
                'searching keeps answering: fill the index with ten thousand '
                'items, start a rebuild and type in the search box while it '
                'runs. Optimize buys the fastest searches by blocking '
                'writes; verify asks SQLite whether the tables are sound.',
            children: [
              OutlinedButton(
                onPressed: runner.isRunning ? null : runner.rebuild,
                child: const Text('Rebuild the whole index'),
              ),
              OutlinedButton(
                onPressed: runner.isRunning ? null : runner.optimize,
                child: const Text('Optimize'),
              ),
              OutlinedButton(
                onPressed: runner.isRunning ? null : runner.verify,
                child: const Text('Verify'),
              ),
            ],
          ),

          const LabStuckCard(),
          const LabAttachmentCard(),
        ],
      ),
    );
  }
}

/// Why the index was last filled from scratch, and when.
///
/// Worth its own line because the interesting case happens before this
/// screen exists: a version of the package that stores documents differently
/// repairs the index inside `start()`, long before anything can listen to
/// the events, and `lastRebuild` is what is left to see it by.
class _LastRebuild extends StatelessWidget {
  const _LastRebuild({required this.rebuild});

  final RebuildStarted? rebuild;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rebuild = this.rebuild;

    return Text(
      rebuild == null
          ? 'Last rebuild: none — the index has never had to be filled from '
                'scratch on this device.'
          : 'Last rebuild: ${_reasonOf(rebuild.reason)}, at '
                '${TimeOfDay.fromDateTime(rebuild.at.toLocal()).format(context)}, '
                '${rebuild.kinds.length} '
                '${rebuild.kinds.length == 1 ? 'kind' : 'kinds'} '
                '(${rebuild.kinds.join(', ')}).',
      style: theme.textTheme.bodySmall,
    );
  }

  static String _reasonOf(RebuildReason reason) => switch (reason) {
    RebuildReason.firstStart => 'first start',
    RebuildReason.indexVersion => 'the app changed SearchConfig.indexVersion',
    RebuildReason.storageVersion =>
      'storageVersion — a new version of the package stores documents '
          'differently and repaired the index by itself',
    RebuildReason.manual => 'asked for by hand',
  };
}
