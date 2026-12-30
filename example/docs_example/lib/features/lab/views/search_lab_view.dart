import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:docs_example/features/lab/cubit/search_lab_events_cubit.dart';
import 'package:docs_example/features/lab/cubit/search_lab_runner.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart';
import 'package:docs_example/features/lab/views/lab_run_query.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/widgets/lab_attachment_card.dart';
import 'package:docs_example/features/lab/widgets/lab_card.dart';
import 'package:docs_example/features/lab/widgets/lab_generator_bar.dart';
import 'package:docs_example/features/lab/widgets/lab_stuck_card.dart';
import 'package:docs_example/features/lab/widgets/scenario_rows.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:search_engine/search_engine.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/lab/search`: the Search lab, in a tab of its own in the demo's
/// window — opened from the lab.
final class SearchLabRoute extends AppRoute
    with
        RequiresSignIn,
        DemoTab,
        DemoItemTab,
        RouteQueryParameters,
        RunQuery,
        RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  @override
  DemoSection get section => DemoSection.lab;

  @override
  IconData get tabIcon => LucideIcons.database;

  @override
  String get tabLabel => 'Search lab';

  @override
  Uri toUri() => locationWithRun(DemoRouteId.searchLab);

  @override
  String get title => 'Search lab · Demo';

  @override
  String get description =>
      'The search index against what it has to survive: an old row pulled '
      'late, a poisoned row, a failed attachment, a delete from another '
      'device.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SearchLabView(route: this);
}

/// Where you can feel what the index does — the earlier demo's Search lab.
///
/// The todo list will never hold a hundred thousand rows, so this page
/// writes them: local-only articles, quotes and messages, generated from a
/// seed so a word like "zanzibar" has a hit count you can predict. What it
/// shows is measured on this device — the insert time, the indexing time,
/// documents per second, and on the search tab the query time. The numbers
/// about indexing come from `SearchEngine.events` and `watchIndexState()`,
/// what any app would use for a progress bar.
final class const SearchLabView({
  required final SearchLabRoute route,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    final rows = <Widget>[
      Text(
        'These rows live on this device only — no server, no outbox, no '
        'sync. They are indexed exactly like todos and notes, which is the '
        'point: searching has nothing to do with syncing.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      _LastRebuild(rebuild: session.search.lastRebuild),
      LabCard(
        title: 'Fill the index',
        explanation:
            'The same buttons sit over the search results, so you can add '
            'rows and search them without leaving the tab.',
        children: [
          SizedBox(
            width: double.infinity,
            child: LabGeneratorBar(session: session),
          ),
        ],
      ),
      const _Indexing(),
      LabCard(
        title: 'Add one item',
        explanation:
            'Write a single row by hand and watch how long it takes to turn '
            'up in a search. Nobody tells the index about it.',
        children: [
          FilledButton.tonal(
            onPressed: () =>
                unawaited(DI.coordinator.push(LabNewItemSheetRoute())),
            child: const Text('Add one item…'),
          ),
        ],
      ),
      _Repair(session: session),
      LabStuckCard(search: session.search),
      const LabAttachmentCard(),
      AppSectionHeader(
        title: 'Search scenarios',
        count: searchScenarios.length,
        dense: true,
      ),
      Text(
        'The index against the conditions it has to survive — an old row '
        'pulled late, a poisoned row, an attachment that fails, a delete '
        'from another device, a rebuild under a search — each as a user '
        'made up for the run, on a scratch database; the ones that need a '
        'server use ${session.environment.backendUrl}.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    ];
    return LabScope(
      session: session,
      child: MultiBlocSignalProvider(
        providers: [
          BlocSignalProvider<SearchLabEventsCubit>(
            create: (_) => SearchLabEventsCubit(session.search),
          ),
          BlocSignalProvider<ScenariosCubit>(
            create: (_) => ScenariosCubit.of(
              session,
              scratch: 'search',
              scenarios: searchScenarios,
              wipe: wipeSearchScenarioDatabase,
              queries: route.queryNotifier,
              onRunTaken: () => route.runTaken(DI.coordinator),
              log: DI.talker.info,
            ),
          ),
        ],
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const DemoPageHeader(title: 'Search lab', section: DemoSection.lab),
            Expanded(
              child: BlocSignalBuilder<ScenariosCubit, ScenariosState>(
                builder: (context, scenarios) {
                  final all = [...rows, ...ScenarioRows.of(context, scenarios)];
                  return SuperListView.separated(
                    padding: const .fromLTRB(
                      AppTokens.spaceMd,
                      AppTokens.spaceMd,
                      AppTokens.spaceMd,
                      AppTokens.space2xl,
                    ),
                    itemCount: all.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppTokens.spaceMd),
                    itemBuilder: (context, index) => all[index],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why the index was last filled from scratch, and when.
///
/// Worth its own line because the interesting case happens before this
/// page exists: a version of the package that stores documents differently
/// repairs the index inside `start()`, long before anything can listen to
/// the events, and `lastRebuild` is what is left to see it by.
class _LastRebuild extends StatelessWidget {
  const new({required this.rebuild});

  final RebuildStarted? rebuild;

  static String _reasonOf(RebuildReason reason) => switch (reason) {
    RebuildReason.firstStart => 'first start',
    RebuildReason.indexVersion => 'the app changed SearchConfig.indexVersion',
    RebuildReason.storageVersion =>
      'storageVersion — a new version of the package stores documents '
          'differently and repaired the index by itself',
    RebuildReason.manual => 'asked for by hand',
  };

  @override
  Widget build(BuildContext context) {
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
      style: AppTypography.of(context).data,
    );
  }
}

/// The batch under way, what the last pass did, and the last document the
/// engine could not index.
///
/// A pass is a transient state ([AppSettled]): one that ends within the
/// design's delay only changes the line of the last pass; one that lasts
/// shows its bar for at least the design's minimum, and the rows below
/// slide when it comes and goes ([AppAnimatedBody]).
class _Indexing extends StatelessWidget {
  const new();

  static bool _indexing(SearchLabEvents events) => events.indexing != null;

  @override
  Widget build(BuildContext context) => AppAnimatedBody(
    child: AppSettled<SearchLabEvents>(
      value: context.value<SearchLabEventsCubit, SearchLabEvents>(),
      isPending: _indexing,
      builder: _events,
    ),
  );

  Widget _events(BuildContext context, SearchLabEvents events) {
    final progress = events.indexing;
    final data = AppTypography.of(context).data;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        if (progress != null) ...[
          LinearProgressIndicator(
            value: progress.progress,
            semanticsLabel: 'Indexing',
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            'Indexing ${progress.done} of ${progress.total} '
            '${nounOf(progress.total, 'document')}',
            style: data,
          ),
        ],
        for (final line in [events.lastPass, events.lastFailure])
          if (line != null) Text(line, style: data),
        if (progress == null &&
            events.lastPass == null &&
            events.lastFailure == null)
          Text('No indexing pass since this page opened.', style: data),
      ],
    );
  }
}

/// Rebuild, optimize, verify — the runner's, so no two run at once. A run
/// that lasts the design's delay shows its progress in its own button.
class _Repair extends StatelessWidget {
  const new({required this.session});

  final Session session;

  static bool _running(SearchLabRun run) => run.running;

  @override
  Widget build(BuildContext context) {
    final runner = session.labRunner;
    return BlocSignalBuilder<SearchLabRunner, SearchLabRun>(
      bloc: runner,
      buildWhen: (previous, current) =>
          previous.running != current.running || previous.task != current.task,
      builder: (context, now) => AppSettled<SearchLabRun>(
        value: now,
        isPending: _running,
        builder: (context, run) {
          VoidCallback? start(Future<void> Function() action) =>
              run.running ? null : () => unawaited(action());
          Widget label(SearchLabTask task, String text) =>
              AppButtonProgress(busy: run.runs(task), child: Text(text));
          return LabCard(
            title: 'Repair and tidy the index',
            explanation:
                'Rebuilding keeps the rows and throws only the documents away '
                '— what you do when an index has gone wrong without changing '
                'SearchConfig.indexVersion for everybody. It builds the new '
                'documents beside the live ones and swaps them, so searching '
                'keeps answering: fill the index with ten thousand items, '
                'start a rebuild and type in the search box while it runs. '
                'Optimize buys the fastest searches by blocking writes; verify '
                'asks SQLite whether the tables are sound. What they did is '
                'the line under "Fill the index".',
            children: [
              OutlinedButton(
                onPressed: start(runner.rebuild),
                child: label(SearchLabTask.rebuild, 'Rebuild the whole index'),
              ),
              OutlinedButton(
                onPressed: start(runner.optimize),
                child: label(SearchLabTask.optimize, 'Optimize'),
              ),
              OutlinedButton(
                onPressed: start(runner.verify),
                child: label(SearchLabTask.verify, 'Verify'),
              ),
            ],
          );
        },
      ),
    );
  }
}
