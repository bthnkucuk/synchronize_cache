import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/clock_cubit.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// `/app/sync`: "When will it sync, and how do I make it sync now?" — the
/// sync panel, a sheet over the demo's window, opened by the sync status in
/// its title bar.
///
/// Everything the reader needs to predict the app is on it: what is
/// queued, when the next automatic run is due, whether changes go out as
/// they are made, whether live updates are on — and the four buttons that
/// do it by hand. How a run went is the sync's message, which the window
/// shows once the panel is closed; the panel's own line says it too.
final class SyncPanelSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'SyncPanelSheet';

  /// Opened by its URL, over the first tab.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.syncPanel);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DI.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return SyncPanelView(session: session);
  }
}

/// The sync panel's content, following the session's sync and its live
/// feed, with a countdown to the next automatic run.
final class SyncPanelView extends StatelessWidget {
  const new({super.key, required this.session});

  final Session session;

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  /// Runs [action] — a button — and lets the sync say how it went; a run
  /// that fails has said so already.
  static void _run(Future<Object?> Function() action) =>
      unawaited(action().then<void>((_) {}, onError: (Object _) {}));

  @override
  Widget build(BuildContext context) {
    final sync = session.sync.service;
    return BlocSignalProvider<ClockCubit>(
      create: (_) => ClockCubit(),
      child: BlocSignalBuilder<SyncService, SyncServiceState>(
        bloc: sync,
        builder: (context, state) =>
            BlocSignalBuilder<LiveUpdates, LiveUpdatesStatus>(
              bloc: sync.live,
              builder: (context, live) {
                final now = context.value<ClockCubit, DateTime>();
                final remaining = sync.timeUntilNextAutoSync(now);
                final last = state.lastSync;
                final busy = state.isSyncing;
                return AppSheetLayout(
                  title: 'Sync',
                  subtitle:
                      '${counted(state.pending, 'change')} waiting to be sent'
                      '${state.stuck == 0 ? '' : ', ${state.stuck} stuck'}',
                  body: Column(
                    crossAxisAlignment: .stretch,
                    children: [
                      _LiveLine(live: live),
                      if (last != null) ...[
                        const SizedBox(height: AppTokens.spaceXs),
                        Text(
                          'Last: ${last.headline} at ${_time(last.at)}'
                          '${last.firstError == null ? '' : ' — '
                                    '${last.firstError!.words}'}',
                          style: AppTypography.of(context).data,
                        ),
                      ],
                      const Divider(height: AppTokens.spaceLg),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: state.autoSync.enabled,
                        onChanged: (enabled) => unawaited(
                          sync.setAutoSync(
                            state.autoSync.copyWith(enabled: enabled),
                          ),
                        ),
                        title: const Text('Automatic sync'),
                        subtitle: Text(
                          state.autoSync.enabled
                              ? (remaining == null
                                    ? 'Starting…'
                                    : 'Next automatic sync in '
                                          '${formatCountdown(remaining)}')
                              : 'Off — changes stay on this device until you '
                                    'press Send now',
                        ),
                      ),
                      if (state.autoSync.enabled)
                        Wrap(
                          spacing: AppTokens.spaceSm,
                          runSpacing: AppTokens.spaceSm,
                          children: [
                            for (final interval in autoSyncIntervals)
                              ChoiceChip(
                                key: ValueKey(interval),
                                label: Text(describeInterval(interval)),
                                selected: state.autoSync.interval == interval,
                                onSelected: (_) => unawaited(
                                  sync.setAutoSync(
                                    state.autoSync.copyWith(interval: interval),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      const Divider(height: AppTokens.spaceLg),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: state.pushOnChange,
                        onChanged: (enabled) =>
                            unawaited(sync.setPushOnChange(enabled: enabled)),
                        title: const Text('Send right after every change'),
                        subtitle: Text(
                          'Waits ${sync.pushDebounce.inMilliseconds} ms '
                          'after your last edit, so a burst of edits is one '
                          'request. Receiving still waits for a sync.',
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: live.enabled,
                        onChanged: (enabled) =>
                            unawaited(sync.setLiveUpdates(enabled: enabled)),
                        title: const Text('Live updates'),
                        subtitle: Text(
                          live.enabled
                              ? "${live.description}. Another device's "
                                    'change arrives within a second.'
                              : "Off — another device's change arrives at "
                                    'the next automatic sync or Get changes.',
                        ),
                      ),
                      const Divider(height: AppTokens.spaceLg),
                      Wrap(
                        spacing: AppTokens.spaceSm,
                        runSpacing: AppTokens.spaceSm,
                        children: [
                          FilledButton.icon(
                            onPressed: busy ? null : () => _run(sync.sendNow),
                            icon: const Icon(LucideIcons.upload),
                            label: const Text('Send now'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => _run(sync.getChanges),
                            icon: const Icon(LucideIcons.download),
                            label: const Text('Get changes'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : () => _run(sync.sync),
                            icon: const Icon(LucideIcons.refreshCw),
                            label: const Text('Sync now'),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => _run(sync.fullResync),
                            icon: const Icon(LucideIcons.listRestart),
                            label: const Text('Full resync'),
                          ),
                        ],
                      ),
                      if (state.stuck > 0) ...[
                        const SizedBox(height: AppTokens.spaceSmPlus),
                        Wrap(
                          spacing: AppTokens.spaceSm,
                          runSpacing: AppTokens.spaceSm,
                          children: [
                            FilledButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _run(() async {
                                      await sync.retryStuck();
                                      return sync.sendNow();
                                    }),
                              icon: const Icon(LucideIcons.rotateCw),
                              label: Text('Retry stuck (${state.stuck})'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(
                                DI.coordinator.push(SyncDiscardDialogRoute()),
                              ),
                              icon: const Icon(LucideIcons.trash2),
                              label: const Text('Discard stuck'),
                            ),
                          ],
                        ),
                      ],
                      if (busy) ...[
                        const SizedBox(height: AppTokens.spaceSmPlus),
                        LinearProgressIndicator(
                          value: state.progress == 0 ? null : state.progress,
                          semanticsLabel: 'Syncing',
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
      ),
    );
  }
}

/// The live feed's state in a line, with its lamp.
class _LiveLine extends StatelessWidget {
  const new({required this.live});

  final LiveUpdatesStatus live;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (icon, tone) = switch (live.state) {
      LiveUpdatesState.connected => (LucideIcons.zap, AppTone.positive),
      LiveUpdatesState.connecting ||
      LiveUpdatesState.reconnecting => (LucideIcons.wifiOff, AppTone.caution),
      LiveUpdatesState.off => (LucideIcons.cloudOff, AppTone.neutral),
    };
    return Row(
      children: [
        Icon(icon, size: AppTokens.iconSm, color: colors.text(tone)),
        const SizedBox(width: AppTokens.spaceSm),
        Expanded(
          child: Text(
            live.description,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.text(tone)),
          ),
        ),
      ],
    );
  }
}
