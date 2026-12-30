import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/sync_log/widgets/operation_page.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/sync-log/:runId?op=2`: one run of the sync, told — what started
/// it, what it synced and how it ended, then a page per record it touched:
/// what this device sent or what arrived, from which device, the conflict
/// and its strategy, and field by field who won and why. A sheet over the
/// sync log, opened by a run's row.
///
/// The page on screen is in the URL (`?op=`, 1-based), read through
/// `route.selectorBuilder`: a refresh or a link opens the same record, and
/// turning pages replaces the history entry — they are not places to go
/// back to.
final class SyncRunSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet, RouteQueryParameters {
  new({required this.runId, Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// The run's id: `SyncRun.id`.
  final String runId;

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  @override
  List<Object?> get props => [runId];

  @override
  String get sheetName => 'SyncRunSheet';

  /// Opened by its URL, over the sync log.
  @override
  AppRoute get parent => SyncLogTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  /// The record on screen, 0-based, as [queries] say it.
  static int pageOf(Map<String, String> queries) =>
      ((int.tryParse(queries[pageKey] ?? '') ?? 1) - 1).clamp(0, 1 << 30);

  /// The query that names the record on screen.
  static const pageKey = 'op';

  @override
  Uri toUri() => appLocation(
    DemoRouteId.syncRun,
    pathParameters: {'runId': runId},
    query: queries,
  );

  /// Shows record [index], and says so in the URL in place.
  void showPage(CoordinatorCore coordinator, int index) {
    queryNotifier.value = {...queries, pageKey: '${index + 1}'}
      ..removeWhere((key, value) => key == pageKey && value == '1');
    coordinator.markNeedRebuild(historyIntent: NavigationHistoryIntent.replace);
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return SyncRunSheetView(route: this, session: session);
  }
}

/// The run's sheet: waits for the runs kept from before when it is opened
/// by its URL, and says so when the log no longer has the run.
final class SyncRunSheetView extends StatelessWidget {
  const new({super.key, required this.route, required this.session});

  final SyncRunSheetRoute route;
  final Session session;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SyncRunLog, SyncRunLogState>(
        bloc: session.sync.runs,
        buildWhen: (previous, current) =>
            previous.loaded != current.loaded ||
            previous.byId(route.runId) != current.byId(route.runId),
        builder: (context, state) {
          final run = state.byId(route.runId);
          return AppPending(
            pending: run == null && !state.loaded,
            label: 'Loading the run',
            builder: (context) => run == null
                ? const _Gone(key: ValueKey('gone'))
                : _RunSheet(key: const ValueKey('run'), route: route, run: run),
          );
        },
      );
}

class _Gone extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => const AppSheetLayout(
    title: 'This run is no longer in the log',
    body: AppEmptyState(
      icon: LucideIcons.history,
      title: 'Nothing to show',
      message:
          'The sync log keeps the last 50 runs, and Clear forgets them all. '
          'Open a run from the log to see what it did.',
    ),
  );
}

class _RunSheet extends StatelessWidget {
  const new({super.key, required this.route, required this.run});

  final SyncRunSheetRoute route;
  final SyncRun run;

  @override
  Widget build(BuildContext context) {
    final operations = run.operations;
    final took = runTook(run);
    return AppSheetLayout(
      title: '${runTitle(run)} · ${clockTime(run.startedAt)}',
      subtitle: [runKinds(run).join(', '), ?took].join(' · '),
      body: Column(
        crossAxisAlignment: .stretch,
        children: [
          RunHeader(run: run),
          const SizedBox(height: AppTokens.spaceLg),
          if (operations.isEmpty)
            Text(
              run.running
                  ? 'Nothing sent or received yet.'
                  : 'Nothing was sent and nothing arrived: there was nothing '
                        'queued here, and nothing new on the server.',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else if (operations.length == 1)
            OperationPage(run: run, op: operations.single)
          else
            route.selectorBuilder<int>(
              selector: SyncRunSheetRoute.pageOf,
              builder: (context, page) => AppPager(
                count: operations.length,
                index: page.clamp(0, operations.length - 1),
                itemLabel: 'Operation',
                autofocus: true,
                onChanged: (index) => route.showPage(DI.coordinator, index),
                itemBuilder: (context, index) =>
                    OperationPage(run: run, op: operations[index]),
              ),
            ),
          if (run.omitted > 0) ...[
            const SizedBox(height: AppTokens.spaceMd),
            Text(
              '…and ${counted(run.omitted, 'more record')}: a run keeps the '
              'first ${run.operations.length}.',
              style: AppTypography.of(context).data
                  .copyWith(color: AppColors.of(context).inkMuted),
            ),
          ],
          if (run.notes.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceLg),
            AppSectionHeader(
              title: "In the sync's own words",
              count: run.notes.length,
              dense: true,
            ),
            for (final note in run.notes)
              Padding(
                padding: const .only(top: AppTokens.spaceXs),
                child: Text(note, style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => unawaited(DI.coordinator.pop()),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// What a run was: what started it, its counts, how it ended.
final class RunHeader extends StatelessWidget {
  const new({super.key, required this.run});

  final SyncRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final counts = run.counts;
    final pages = runPages(run);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppSettled<bool>(
              value: run.running,
              isPending: (running) => running,
              builder: (context, running) => running
                  ? const AppLoadingStamp('Running')
                  : AppStamp(
                      run.failed ? 'Failed' : 'Done',
                      tone: run.failed ? AppTone.negative : AppTone.positive,
                    ),
            ),
            AppStamp(
              '${counts.sent} sent',
              icon: LucideIcons.cloudUpload,
              tone: counts.sent > 0 ? AppTone.positive : AppTone.neutral,
            ),
            // What arrived from elsewhere and changed here; another
            // device's rows read again as they were (QA round 5, CT-2) and
            // this device's own changes that came back (QA round 4, N29)
            // apart.
            AppStamp(
              '${counts.news} received',
              icon: LucideIcons.cloudDownload,
              tone: counts.news > 0 ? AppTone.info : AppTone.neutral,
            ),
            if (counts.readAgain > 0)
              AppStamp(
                '${counts.readAgain} read again',
                icon: LucideIcons.checkCheck,
              ),
            if (counts.echoes > 0)
              AppStamp(
                '${counted(counts.echoes, 'own change')} back',
                icon: LucideIcons.undo2,
              ),
            if (counts.conflicts > 0)
              AppStamp(
                counted(counts.conflicts, 'conflict'),
                icon: LucideIcons.gitMerge,
                tone: AppTone.conflict,
              ),
            if (counts.errors > 0)
              AppStamp(
                counted(counts.errors, 'error'),
                icon: LucideIcons.octagonAlert,
                tone: AppTone.negative,
              ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSmPlus),
        Text(runCause(run), style: theme.textTheme.bodyMedium),
        const SizedBox(height: AppTokens.spaceXs),
        Text(
          runCounts(run),
          style: AppTypography.of(context).data
              .copyWith(color: AppColors.of(context).inkMuted),
        ),
        if (pages != null) ...[
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            run.failed
                ? 'Stored before it failed — $pages. Each page moved the '
                      'cursor: the next pull goes on after the last one.'
                : 'Pulled page by page — $pages. Each page moved the cursor, '
                      'so an interrupted pull goes on from the last one.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (run.error case final error?) ...[
          const SizedBox(height: AppTokens.spaceSmPlus),
          AppCallout(
            tone: AppTone.negative,
            title: 'It failed: $error',
            child: const Text(
              'What was not sent stays queued, and a pull goes on from its '
              'cursor at the next sync.',
            ),
          ),
        ],
      ],
    );
  }
}
