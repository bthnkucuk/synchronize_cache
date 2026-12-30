import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/cubit/cases_cubit.dart';
import 'package:docs_example/features/cases/data/case_catalogue.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/cases/views/case_preferences_sheet_view.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/lab/widgets/experiment_card.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/model/table_catalogue.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A button of a case: its own work in place, blocked while another
/// button's runs — the lab's buttons ([AppBusyButton]).
Widget caseButton(
  BuildContext context,
  Future<void> Function() action,
  String label, {
  bool filled = false,
}) {
  final busy = context.select<CasesCubit, bool>((cubit) => cubit.value.busy);
  return AppBusyButton(
    key: ValueKey(label),
    onPressed: action,
    blocked: busy,
    builder: (context, onPressed, busy) {
      final child = AppButtonProgress(busy: busy, child: Text(label));
      return filled
          ? FilledButton(onPressed: onPressed, child: child)
          : OutlinedButton(onPressed: onPressed, child: child);
    },
  );
}

/// Opens the docs at [sync]'s entry of `docs/cases.md`.
Future<void> openCaseDocs(SyncCase sync) => DI.site.openLink(
  DocsPageRoute(slug: 'cases', anchor: HeadingSlugger.slugOf(sync.heading)),
);

/// The table of the Tables page the case [id] runs on, or `null` for a
/// case that touches none of them.
String? tableOfCase(String id) => switch (id) {
  'C3' || 'P1' || 'P2' || 'L2' || 'L4' || 'L5' => CaseKinds.tags,
  'L6' => FeatureKinds.readings,
  'C4' => CaseKinds.preferences,
  'C5' => CaseKinds.progress,
  'C6' => CaseKinds.counters,
  _ => [
    for (final table in shownTables)
      if (table.caseIds.contains(id)) table.kind,
  ].firstOrNull,
};

/// "See the table": the Tables page, at the table [sync] runs on; nothing
/// for a case that touches none.
Widget? seeTheTable(SyncCase sync) {
  final table = tableOfCase(sync.id);
  // A case that runs on the Tables page has its place's link already.
  if (table == null || sync.place == CasePlace.tables) return null;
  return TextButton.icon(
    key: ValueKey('see ${sync.id}'),
    onPressed: () => unawaited(TablesTab.open(table: table)),
    icon: const Icon(LucideIcons.table2),
    label: Text('See the table · $table'),
  );
}

/// A case that runs on the Cases page: what it shows, its current value,
/// its buttons, what the sync log will say — and the way to the last run,
/// where it says it, and to its entry in the docs.
final class CaseCard extends StatelessWidget {
  const new({
    super.key,
    required this.sync,
    required this.session,
    required this.controls,
    this.value,
    this.strategy,
  });

  final SyncCase sync;
  final Session session;

  /// The records as this device has them now.
  final Widget? value;

  /// The buttons.
  final List<Widget> controls;

  /// The table's strategy, stamped.
  final String? strategy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              AppStamp(sync.id, tone: AppTone.accent),
              const SizedBox(width: AppTokens.spaceSm),
              Expanded(
                child: Text(sync.title, style: theme.textTheme.titleMedium),
              ),
              if (strategy case final strategy?) ...[
                const SizedBox(width: AppTokens.spaceSm),
                Flexible(
                  child: AppStamp(
                    strategy,
                    icon: LucideIcons.gitMerge,
                    tone: AppTone.conflict,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppTokens.spaceSm),
          Text(sync.feature, style: theme.textTheme.bodyMedium),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            sync.api,
            style: AppTypography.of(context).data
                .copyWith(color: colors.inkMuted),
          ),
          if (value case final value?) ...[
            const SizedBox(height: AppTokens.spaceSmPlus),
            value,
          ],
          const SizedBox(height: AppTokens.spaceSmPlus),
          LabButtons(children: controls),
          const SizedBox(height: AppTokens.spaceSmPlus),
          Text(
            'The sync log says: ${sync.log}',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Wrap(
            spacing: AppTokens.spaceSm,
            children: [
              LastRunButton(session: session),
              ?seeTheTable(sync),
              TextButton.icon(
                onPressed: () => unawaited(openCaseDocs(sync)),
                icon: const Icon(LucideIcons.bookOpen),
                label: const Text('In the docs'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens the sheet of the sync log's latest run — where a case's outcome is
/// told. Disabled while the log has none.
final class LastRunButton extends StatelessWidget {
  const new({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SyncRunLog, SyncRunLogState>(
        bloc: session.sync.runs,
        buildWhen: (previous, current) =>
            previous.runs.firstOrNull?.id != current.runs.firstOrNull?.id,
        builder: (context, state) {
          final latest = state.runs.firstOrNull;
          return TextButton.icon(
            onPressed: latest == null
                ? null
                : () => unawaited(
                    DI.coordinator.push(SyncRunSheetRoute(runId: latest.id)),
                  ),
            icon: const Icon(LucideIcons.history),
            label: const Text('Open the last run'),
          );
        },
      );
}

/// A case that runs somewhere else in the demo — an experiment, a
/// scenario, a lab — or that has no case yet, and why.
final class CaseRow extends StatelessWidget {
  const new({super.key, required this.sync});

  final SyncCase sync;

  /// Where [sync] runs, and how to get there; `null` for nowhere.
  static (String, Future<void> Function())? placeOf(SyncCase sync) =>
      switch (sync.place) {
        CasePlace.experiment => (
          'Lab · experiment ${sync.at}',
          () => DemoTabs.open(LabTab()),
        ),
        CasePlace.syncScenarios => (
          'Sync scenarios · ${sync.at}',
          () => DemoTabs.open(SyncLabRoute()),
        ),
        CasePlace.usersLab => (
          'Users lab',
          () => DemoTabs.open(UsersLabRoute()),
        ),
        CasePlace.searchLab => (
          'Search lab',
          () => DemoTabs.open(SearchLabRoute()),
        ),
        CasePlace.searchTab => ('Search', () => DemoTabs.open(SearchTab())),
        CasePlace.syncPanel => (
          'Sync panel',
          () => DI.coordinator.push(SyncPanelSheetRoute()),
        ),
        CasePlace.tables => (
          'Tables · ${sync.at}',
          () => TablesTab.open(table: sync.at),
        ),
        CasePlace.here || CasePlace.nowhere => null,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final place = placeOf(sync);
    return AppCard(
      raised: false,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            crossAxisAlignment: .start,
            children: [
              AppStamp(sync.id),
              const SizedBox(width: AppTokens.spaceSm),
              Expanded(
                child: Text(sync.title, style: theme.textTheme.titleSmall),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Text(sync.feature, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            sync.api,
            style: AppTypography.of(context).data
                .copyWith(color: colors.inkMuted),
          ),
          if (sync.place != CasePlace.nowhere) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text('Run it: ${sync.steps}', style: theme.textTheme.bodySmall),
            Text(
              'The sync log says: ${sync.log}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkMuted,
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceXs),
          Wrap(
            spacing: AppTokens.spaceSm,
            children: [
              if (place != null)
                TextButton.icon(
                  onPressed: () => unawaited(place.$2()),
                  icon: const Icon(LucideIcons.arrowUpRight),
                  label: Text(place.$1),
                ),
              ?seeTheTable(sync),
              TextButton.icon(
                onPressed: () => unawaited(openCaseDocs(sync)),
                icon: const Icon(LucideIcons.bookOpen),
                label: const Text('In the docs'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The runnable cases' own cards, by case id; `null` for a case that runs
/// elsewhere.
Widget? runnableCase(BuildContext context, SyncCase sync, Session session) {
  final cubit = context.read<CasesCubit>();
  final theme = Theme.of(context);
  Widget line(String text) => Text(text, style: theme.textTheme.bodyMedium);
  return switch (sync.id) {
    'C3' => BlocSignalBuilder<CasesCubit, CasesState>(
      builder: (context, state) {
        final tag = cubit.caseTag;
        final others = state.tags.length - (tag == null ? 0 : 1);
        return CaseCard(
          sync: sync,
          session: session,
          strategy: 'serverWins',
          value: tag == null
              ? line('Set the cases up first.')
              : line(
                  'The case\'s tag: “${tag.name}”'
                  '${others > 0 ? ', and ${counted(others, 'other tag')}' : ''}.',
                ),
          controls: [
            caseButton(context, cubit.renameTagHere, 'Rename here'),
            caseButton(
              context,
              cubit.renameTagElsewhere,
              'Another device renames it',
            ),
            caseButton(context, cubit.sendNow, 'Send now', filled: true),
          ],
        );
      },
    ),
    'C4' => BlocSignalBuilder<CasesCubit, CasesState>(
      builder: (context, state) {
        final preference = state.preference;
        return CaseCard(
          sync: sync,
          session: session,
          strategy: 'clientWins',
          value: preference == null
              ? line('Set the cases up first.')
              : line(
                  'This device: theme ${preference.theme}, compact '
                  '${preference.compact ? 'on' : 'off'}, notifications '
                  '${preference.notifications ? 'on' : 'off'}.',
                ),
          controls: [
            OutlinedButton.icon(
              onPressed: preference == null
                  ? null
                  : () => unawaited(
                      DI.coordinator.push(CasePreferencesSheetRoute()),
                    ),
              icon: const Icon(LucideIcons.slidersHorizontal),
              label: const Text('Edit here'),
            ),
            caseButton(
              context,
              cubit.changePreferencesElsewhere,
              'Another device changes them',
            ),
            caseButton(context, cubit.sendNow, 'Send now', filled: true),
          ],
        );
      },
    ),
    'C5' => BlocSignalBuilder<CasesCubit, CasesState>(
      builder: (context, state) {
        final progress = state.progress;
        return CaseCard(
          sync: sync,
          session: session,
          strategy: 'lastWriteWins',
          value: Column(
            crossAxisAlignment: .stretch,
            children: [
              line(
                progress == null
                    ? 'Set the cases up first.'
                    : '${progress.title}: page ${progress.page} of '
                          '${progress.pages}.',
              ),
              const SizedBox(height: AppTokens.spaceSm),
              Text("This device's clock", style: theme.textTheme.labelLarge),
              const SizedBox(height: AppTokens.spaceXs),
              SegmentedButton<Duration>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: Duration(hours: -2),
                    label: Text('2 h behind'),
                  ),
                  ButtonSegment(value: Duration.zero, label: Text('On time')),
                  ButtonSegment(
                    value: Duration(hours: 2),
                    label: Text('2 h ahead'),
                  ),
                ],
                selected: {state.skew},
                onSelectionChanged: (picked) => cubit.setSkew(picked.first),
              ),
            ],
          ),
          controls: [
            caseButton(context, cubit.readHere, 'Read 10 pages here'),
            caseButton(
              context,
              cubit.readElsewhere,
              'Another device turns 25 pages',
            ),
            caseButton(context, cubit.sendNow, 'Send now', filled: true),
          ],
        );
      },
    ),
    'C6' => BlocSignalBuilder<CasesCubit, CasesState>(
      builder: (context, state) {
        final counter = state.counter;
        return CaseCard(
          sync: sync,
          session: session,
          strategy: 'merge',
          value: line(
            counter == null
                ? 'Set the cases up first.'
                : '${counter.name}: ${counter.total} — '
                      '${[for (final MapEntry(:key, :value) in counter.counts.entries) '${key == LabActions.device ? 'the Lab' : 'device $key'} $value'].join(' · ')}.',
          ),
          controls: [
            caseButton(context, cubit.incrementHere, '+1 here'),
            caseButton(context, cubit.incrementElsewhere, 'Another device +2'),
            caseButton(context, cubit.sendNow, 'Send now', filled: true),
          ],
        );
      },
    ),
    'P1' => CaseCard(
      sync: sync,
      session: session,
      value: line(
        'The demo pulls ${CasesCubit.pageSize} rows a page '
        '(SyncConfig.pageSize — the engine\'s default is 500; the demo\'s '
        'is small so that its rows show the pages): '
        '${counted(CasesCubit.manyRows, 'tag')} are '
        '${CasesCubit.manyRows ~/ CasesCubit.pageSize} pages. For P2, arm '
        'the cut first: it fails the tags\' pull after its first page — as '
        'often as the transport tries — so the first Get changes fails '
        'after one page, and the second goes on from its cursor.',
      ),
      controls: [
        caseButton(
          context,
          cubit.addManyElsewhere,
          'Another device adds 1,200 tags',
        ),
        caseButton(context, cubit.cutAfterFirstPage, 'Cut after one page'),
        caseButton(context, cubit.getChanges, 'Get changes', filled: true),
      ],
    ),
    'L2' => CaseCard(
      sync: sync,
      session: session,
      value: line(
        'Live updates must be on (the sync panel). Five writes elsewhere are '
        'five frames on /ws; the listener collects them for 300 ms and runs '
        'one pull of the kind.',
      ),
      controls: [
        caseButton(
          context,
          cubit.burstElsewhere,
          'Another device makes 5 changes',
          filled: true,
        ),
      ],
    ),
    'L4' => CaseCard(
      sync: sync,
      session: session,
      value: line(
        'Switching to another browser tab and back does this for real. The '
        'button goes through the same binding: the app is hidden for a '
        'moment — its frames stop, its automatic sync waits — the Lab\'s '
        'other device adds a tag meanwhile, and the app is back. Live '
        'updates are off for the moment, so only the catch-up can bring the '
        'tag.',
      ),
      controls: [
        caseButton(
          context,
          cubit.awayAndBack,
          'Take the app away and back',
          filled: true,
        ),
      ],
    ),
    'L5' => CaseCard(
      sync: sync,
      session: session,
      value: line(
        'The browser\'s network, every window\'s — not the Lab\'s airplane '
        'switch, which is this device\'s alone and stops its requests. The '
        'Wi-Fi off and on, or DevTools → Network → Offline, does this for '
        'real. The button pretends: the network drops, the Lab\'s other '
        'device adds a tag, and the network is back — with live updates off '
        'for the moment, so only the catch-up can bring the tag.',
      ),
      controls: [
        caseButton(
          context,
          cubit.dropTheNetwork,
          'Drop the network and bring it back',
          filled: true,
        ),
      ],
    ),
    'L6' => CaseCard(
      sync: sync,
      session: session,
      value: line(
        'The readings\' wakes come over socket.io, not /ws: the backend\'s '
        '/socket_io/, through the wake listener\'s SocketIoWakeChannel, '
        'signed in with your token — and an engine of the readings\' own '
        'pulls them (their sends stay the Tables page\'s batches). The button '
        'turns /ws off for the moment and the Lab\'s other device writes a '
        'reading: only socket.io can wake this device for it. The sync '
        'panel\'s Live updates switch is socket.io\'s too, and so is the '
        'Lab\'s airplane switch.',
      ),
      controls: [
        caseButton(
          context,
          cubit.readingOverSocketIo,
          'Another device writes a reading',
          filled: true,
        ),
      ],
    ),
    _ => null,
  };
}
