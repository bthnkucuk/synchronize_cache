import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/widgets/sync_log_row.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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
      "What the demo's sync did on this device, newest first: every push, "
      'pull and conflict of the signed-in user.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const SyncLogView();
}

/// The session's [SyncLog]: every run, every operation sent, every
/// conflict and how it was settled, the live feed coming and going — the
/// last hundred lines, newest first, each also in the app's log (`/logs`).
///
/// "Sync now" runs a sync as the sync panel's button does: how it went is
/// the sync's message, which the window shows as a toast. "Clear" forgets
/// the lines; the app's log keeps them.
final class const SyncLogView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DI.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalBuilder<SyncLog, List<SyncLogEntry>>(
      bloc: session.sync.log,
      builder: (context, entries) => Stack(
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
                    child: AppSectionHeader(
                      title: 'Sync log',
                      subtitle:
                          'What the sync of ${session.userId} did on this '
                          'device, newest first.',
                      count: entries.length,
                      trailing: entries.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear the log',
                              icon: const Icon(LucideIcons.listX),
                              onPressed: session.sync.log.clear,
                            ),
                    ),
                  ),
                ),
                if (entries.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: AppEmptyState(
                      icon: LucideIcons.history,
                      title: 'No sync events yet',
                      message:
                          'Every sync, every change sent, every conflict '
                          'and how it was settled shows up here — press '
                          'Sync now, or change a todo.',
                    ),
                  )
                else
                  SliverPadding(
                    padding: const .fromLTRB(
                      AppTokens.spaceMd,
                      0,
                      AppTokens.spaceMd,
                      AppTokens.space2xl + AppTokens.spaceXl,
                    ),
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
    );
  }
}

/// The sync panel's "Sync now", on the log it fills: no second run while
/// one is going.
class _SyncNow extends StatelessWidget {
  const new({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SyncService, SyncServiceState>(
        bloc: session.sync.service,
        buildWhen: (previous, current) =>
            previous.isSyncing != current.isSyncing,
        builder: (context, state) => FloatingActionButton.extended(
          heroTag: null,
          onPressed: state.isSyncing
              ? null
              : () => unawaited(_sync(session.sync.service)),
          icon: state.isSyncing
              ? const SizedBox.square(
                  dimension: AppTokens.iconMd,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(LucideIcons.refreshCw),
          label: Text(state.isSyncing ? 'Syncing…' : 'Sync now'),
        ),
      );

  static Future<void> _sync(SyncService sync) async {
    try {
      await sync.sync();
    } on Object {
      // The run said how it failed, in the sync's message.
    }
  }
}
