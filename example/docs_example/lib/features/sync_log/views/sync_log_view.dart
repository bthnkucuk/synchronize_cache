import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/value_cubit.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:docs_example/features/sync_log/widgets/sync_log_row.dart';
import 'package:docs_example/features/sync_log/widgets/sync_run_row.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/sync-log`: what the sync of this session did, newest first — a
/// pinned tab of the demo's window.
final class SyncLogTab extends AppRoute with RequiresSignIn, DemoTab, RouteSeo {
  @override
  DemoSection get section => DemoSection.syncLog;

  @override
  Uri toUri() => appLocation(DemoRouteId.syncLog);

  @override
  String get title => 'Sync log · Demo';

  @override
  String get description =>
      "What the demo's sync did on this device, run by run: every change "
      'sent and received, which device it came from, and how each conflict '
      'was settled.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const SyncLogView();
}

/// What the sync log shows: its runs, or every line it wrote.
enum SyncLogShown { runs, lines }

/// The session's sync log: every run of the sync, newest first — what
/// started it, what it sent and received, how long it took — each opening a
/// sheet with a page per record it touched ([SyncRunSheetRoute]). "Every
/// line" shows the log's lines instead, as they were written; each is also
/// in the app's log (`/logs`).
///
/// "Sync now" runs a sync as the sync panel's button does: how it went is
/// the sync's message, which the window shows as a toast. "Clear" forgets
/// the runs — here and in the database — and the lines; the app's log keeps
/// its own.
final class const SyncLogView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<ValueCubit<SyncLogShown>>(
      create: (_) => ValueCubit(SyncLogShown.runs, name: 'SyncLogShown'),
      child: BlocSignalBuilder<SyncRunLog, SyncRunLogState>(
        bloc: session.sync.runs,
        builder: (context, runs) =>
            BlocSignalBuilder<SyncLog, List<SyncLogEntry>>(
              bloc: session.sync.log,
              builder: (context, entries) =>
                  BlocSignalBuilder<ValueCubit<SyncLogShown>, SyncLogShown>(
                    builder: (context, shown) => Stack(
                      children: [
                        Positioned.fill(
                          child: CustomScrollView(
                            slivers: [
                              SliverPadding(
                                padding: const .fromLTRB(
                                  AppTokens.spaceMd,
                                  AppTokens.spaceMd,
                                  AppTokens.spaceMd,
                                  AppTokens.spaceSm,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: _Header(
                                    session: session,
                                    shown: shown,
                                    runs: runs.runs.length,
                                    lines: entries.length,
                                  ),
                                ),
                              ),
                              if (shown == SyncLogShown.runs)
                                ..._runs(context, runs)
                              else
                                ..._lines(entries),
                            ],
                          ),
                        ),
                        PositionedDirectional(
                          end: AppTokens.spaceMd,
                          bottom: AppTokens.spaceMd,
                          child: _SyncNow(session: session),
                        ),
                      ],
                    ),
                  ),
            ),
      ),
    );
  }

  static const _listPadding = EdgeInsets.fromLTRB(
    AppTokens.spaceMd,
    0,
    AppTokens.spaceMd,
    AppTokens.space2xl + AppTokens.spaceXl,
  );

  List<Widget> _runs(BuildContext context, SyncRunLogState state) {
    final runs = state.runs;
    if (runs.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          // The runs kept from before are read when the session opens: a
          // read that lasts shows the loading stamp, a quick one nothing.
          child: AppPending(
            pending: !state.loaded,
            label: 'Loading the runs',
            builder: (_) => const AppEmptyState(
              icon: LucideIcons.history,
              title: 'No runs yet',
              message:
                  'Every sync shows up here as one row: what started it and '
                  'what it sent and received. Tap one to see every record it '
                  'touched — press Sync now, or change a todo.',
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: _listPadding,
        sliver: SuperSliverList.builder(
          itemCount: runs.length,
          // A run's row keeps its element — its focus — as runs arrive
          // above it.
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final index = runs.indexWhere((run) => run.id == key.value);
            return index < 0 ? null : index;
          },
          itemBuilder: (context, index) {
            final run = runs[index];
            return SyncRunRow(
              key: ValueKey(run.id),
              run: run,
              showDivider: index < runs.length - 1,
              onTap: () => unawaited(
                DI.coordinator.push(SyncRunSheetRoute(runId: run.id)),
              ),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _lines(List<SyncLogEntry> entries) {
    if (entries.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: AppEmptyState(
            icon: LucideIcons.history,
            title: 'No sync events yet',
            message:
                'Every sync, every change sent, every conflict and how it '
                'was settled shows up here — press Sync now, or change a '
                'todo.',
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: _listPadding,
        sliver: SuperSliverList.builder(
          itemCount: entries.length,
          itemBuilder: (context, index) {
            // Newest first.
            final entry = entries[entries.length - 1 - index];
            return SyncLogRow(
              key: ObjectKey(entry),
              entry: entry,
              showDivider: index < entries.length - 1,
            );
          },
        ),
      ),
    ];
  }
}

/// The log's head: its title and count, Clear, and what it shows.
class _Header extends StatelessWidget {
  const new({
    required this.session,
    required this.shown,
    required this.runs,
    required this.lines,
  });

  final Session session;
  final SyncLogShown shown;
  final int runs;
  final int lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      AppSectionHeader(
        title: 'Sync log',
        subtitle: shown == SyncLogShown.runs
            ? 'What the sync of ${session.userId} did on this device, run by '
                  'run, newest first.'
            : 'Every line the sync of ${session.userId} wrote on this '
                  'device, newest first.',
        count: shown == SyncLogShown.runs ? runs : lines,
        trailing: runs == 0 && lines == 0
            ? null
            : AppIconButton(
                tooltip: 'Clear the log',
                icon: const Icon(LucideIcons.listX),
                onPressed: () {
                  session.sync.log.clear();
                  unawaited(session.sync.runs.clear());
                },
              ),
      ),
      const SizedBox(height: AppTokens.spaceSm),
      Wrap(
        spacing: AppTokens.spaceMd,
        runSpacing: AppTokens.spaceSm,
        crossAxisAlignment: .center,
        children: [
          SegmentedButton<SyncLogShown>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: SyncLogShown.runs,
                icon: Icon(LucideIcons.history),
                label: Text('Runs'),
              ),
              ButtonSegment(
                value: SyncLogShown.lines,
                icon: Icon(LucideIcons.list),
                label: Text('Every line'),
              ),
            ],
            selected: {shown},
            onSelectionChanged: (picked) =>
                context.read<ValueCubit<SyncLogShown>>().set(picked.first),
          ),
          // What the runs change, table by table: the rows themselves.
          OutlinedButton.icon(
            onPressed: () => unawaited(TablesTab.open()),
            icon: const Icon(LucideIcons.table2),
            label: const Text('Tables'),
          ),
        ],
      ),
    ],
  );
}

/// The sync panel's "Sync now", on the log it fills: no second run while
/// one is going.
///
/// A run is a transient state ([AppPendingBuilder]): one that ends within
/// the design's delay leaves the button as it was; one that lasts shows
/// its progress in the button's icon, in place — its words never change,
/// so the button keeps its width and its place.
class _SyncNow extends StatelessWidget {
  const new({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SyncService, SyncServiceState>(
        bloc: session.sync.service,
        buildWhen: (previous, current) =>
            previous.isSyncing != current.isSyncing,
        builder: (context, state) => AppPendingBuilder(
          pending: state.isSyncing,
          builder: (context, busy) => FloatingActionButton.extended(
            heroTag: null,
            onPressed: busy
                ? null
                : () => unawaited(_sync(session.sync.service)),
            icon: AppButtonProgress(
              busy: busy,
              child: const Icon(LucideIcons.refreshCw),
            ),
            label: const Text('Sync now'),
          ),
        ),
      );

  /// Syncs — nothing while a run is under way: the button looks busy only
  /// once a run has lasted the design's delay.
  static Future<void> _sync(SyncService sync) async {
    if (sync.value.isSyncing) return;
    try {
      await sync.sync();
    } on Object {
      // The run said how it failed, in the sync's message.
    }
  }
}
