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
import 'package:docs_example/features/sync/cubit/clock_cubit.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/remote_changes.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/sync`: "When will it sync, and how do I make it sync now?" — the
/// sync panel, a sheet over the demo's window, opened by the sync status in
/// its title bar.
///
/// Everything the reader needs to predict the app is on it: what is
/// queued, when the next automatic run is due, whether changes go out as
/// they are made, whether live updates are on — and the four buttons that
/// do it by hand. How a run went is the sync's message, which the window
/// shows once the panel is closed; the panel's own line says it too.
///
/// A run is a transient state ([AppSettled]): one that ends within the
/// design's delay changes nothing on the panel but its line; one that lasts
/// disables the buttons, puts its progress in the button that started it
/// ([AppButtonProgress]) — never in a bar under them — and says "Syncing…"
/// in the panel's line, for at least the design's minimum.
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
    final session = DeviceScope.of(context).session.value.session;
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
  /// that fails has said so already. Nothing while [sync] runs: a button
  /// looks busy only once a run has lasted the design's delay, and a press
  /// meanwhile must not start a second one.
  static void _run(SyncService sync, Future<Object?> Function() action) {
    if (sync.value.isSyncing) return;
    unawaited(action().then<void>((_) {}, onError: (Object _) {}));
  }

  static bool _busy(_Run run) => run.busy;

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
              builder: (context, live) => AppSettled<_Run>(
                value: (
                  busy: state.isSyncing,
                  running: state.running,
                  progress: state.progress,
                ),
                isPending: _busy,
                builder: (context, run) {
                  final now = context.value<ClockCubit, DateTime>();
                  final remaining = sync.timeUntilNextAutoSync(now);
                  // A tab that follows runs nothing and opens no feed: its
                  // panel shows the lead tab's, as that tab tells it (QA
                  // round 3's N20, N21).
                  final lead = state.follower ? state.lead : null;
                  final (last, lastElsewhere) = newestRun(
                    state.lastSync,
                    lead?.lastSync,
                  );
                  final liveElsewhere = lead?.live != null;
                  final shownLive = lead?.live ?? live;
                  final elsewhere = liveElsewhere ? ' — in the other tab' : '';
                  final busy = run.busy;
                  // The button whose run shows, with its progress in place.
                  Widget icon(String what, IconData icon) => AppButtonProgress(
                    busy: busy && run.running.contains(what),
                    value: run.progress == 0 ? null : run.progress,
                    child: Icon(icon),
                  );
                  return AppSheetLayout(
                    title: 'Sync',
                    subtitle:
                        '${counted(state.pending, 'change')} waiting to be sent'
                        '${state.stuck == 0 ? '' : ', ${state.stuck} stuck'}',
                    body: Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        _LiveLine(live: shownLive, elsewhere: elsewhere),
                        // Two tabs of this device: the other one sends
                        // (QA 2026-09-28 SD-1).
                        if (state.follower) ...[
                          const SizedBox(height: AppTokens.spaceSm),
                          const AppCallout(
                            tone: AppTone.info,
                            child: Text(
                              'Another tab of this device runs the sync of '
                              'this user: this one sends nothing itself — its '
                              'buttons ask that tab — and the conflicts are '
                              'asked there.',
                            ),
                          ),
                        ],
                        // Always there: what runs, or what ran last.
                        const SizedBox(height: AppTokens.spaceXs),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            busy
                                ? 'Syncing…'
                                : last == null
                                ? 'No sync yet on this device'
                                : '${lastElsewhere ? 'Last, in the other tab' : 'Last'}: '
                                      '${last.headline} at ${_time(last.at)}'
                                      '${last.firstError == null ? '' : ' — '
                                                '${last.firstError!.words}'}',
                            style: AppTypography.of(context).data,
                            // The height of a line of its style, whatever
                            // it says: a dash the font draws from a fallback
                            // must not make the line — and the buttons under
                            // it — move.
                            strutStyle: StrutStyle.fromTextStyle(
                              AppTypography.of(context).data,
                              forceStrutHeight: true,
                            ),
                          ),
                        ),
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
                          // "Starting…" is a transient state: the countdown
                          // that follows within the design's delay replaces
                          // what was there, with nothing between.
                          subtitle: AppSettled<String>(
                            value: state.autoSync.enabled
                                ? (remaining == null
                                      ? _starting
                                      : 'Next automatic sync in '
                                            '${formatCountdown(remaining)}')
                                // Back on screen or online again, the
                                // app catches up too (cases L4, L5).
                                : 'Off — changes wait for Send now, or for '
                                      'the app to catch up',
                            isPending: _isStarting,
                            builder: (context, line) => Text(line),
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
                                      state.autoSync.copyWith(
                                        interval: interval,
                                      ),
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
                          // The outbox folds the edits of one item that
                          // are not on their way yet into one operation.
                          subtitle: Text(
                            'Waits ${sync.pushDebounce.inMilliseconds} ms '
                            "after your last edit, then sends each item's "
                            'edits as one request. Receiving still waits for '
                            'a sync.',
                          ),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: shownLive.enabled,
                          onChanged: (enabled) =>
                              unawaited(sync.setLiveUpdates(enabled: enabled)),
                          title: const Text('Live updates'),
                          subtitle: Text(
                            shownLive.enabled
                                ? '${shownLive.description}$elsewhere. '
                                      "Another device's change arrives "
                                      'within a second.'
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
                              onPressed: busy
                                  ? null
                                  : () => _run(sync, sync.sendNow),
                              icon: icon(
                                SyncService.sendNowRun,
                                LucideIcons.upload,
                              ),
                              label: const Text('Send now'),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _run(sync, sync.getChanges),
                              icon: icon(
                                SyncService.getChangesRun,
                                LucideIcons.download,
                              ),
                              label: const Text('Get changes'),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _run(sync, sync.sync),
                              icon: icon(
                                SyncService.syncRun,
                                LucideIcons.refreshCw,
                              ),
                              label: const Text('Sync now'),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _run(sync, sync.fullResync),
                              icon: icon(
                                SyncService.fullResyncRun,
                                LucideIcons.listRestart,
                              ),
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
                                    : () => _run(sync, () async {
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
                        // What reached this device from another one: the
                        // panel's foot, where it moves no button — right
                        // under them, their hit area's slack the gap.
                        BlocSignalBuilder<RemoteChanges, RemoteChange?>(
                          bloc: session.sync.remoteChanges,
                          builder: (context, change) => RemoteChangeLine(
                            change: change,
                            now: now,
                            self: session.environment.device.id,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
      ),
    );
  }
}

/// What the automatic sync says between being switched on and its first
/// countdown.
const _starting = 'Starting…';

bool _isStarting(String line) => line == _starting;

/// A run as the panel shows it: whether one is under way, the ones a
/// button started, and how far it is.
typedef _Run = ({bool busy, List<String> running, double progress});

/// "Last change from device B · 0.6 s ago": the newest change another
/// device made that reached this one, and how long ago it was made — right
/// after a live update, the time it took to get here — and what it was.
/// One line, always there, so the panel does not move when the first one
/// arrives; a screen reader hears it whole.
final class RemoteChangeLine extends StatelessWidget {
  const new({
    super.key,
    required this.change,
    required this.now,
    required this.self,
  });

  final RemoteChange? change;

  /// The time on the panel's clock.
  final DateTime now;

  /// This device's id: what "this device" is.
  final String self;

  /// [elapsed] as the line says it: tenths of a second under ten seconds,
  /// then seconds, minutes, hours.
  static String ago(Duration elapsed) {
    if (elapsed < const Duration(seconds: 10)) {
      return '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
    }
    if (elapsed < const Duration(minutes: 1)) return '${elapsed.inSeconds} s';
    if (elapsed < const Duration(hours: 1)) return '${elapsed.inMinutes} min';
    return '${elapsed.inHours} h';
  }

  /// What the line says about [change] at [now].
  static String describe(RemoteChange? change, DateTime now, String self) {
    if (change == null) return 'No change from another device yet';
    final what = change.title == null ? change.kind : '“${change.title}”';
    return 'Last change from ${deviceName(change.device, self: self)} · '
        '${ago(change.agoAt(now))} ago — $what';
  }

  @override
  Widget build(BuildContext context) {
    final style = AppTypography.of(context).data;
    return Row(
      children: [
        Icon(
          LucideIcons.arrowDownLeft,
          size: AppTokens.iconSm,
          color: AppColors.of(context).inkMuted,
        ),
        const SizedBox(width: AppTokens.spaceSm),
        Expanded(
          child: Text(
            describe(change, now, self),
            style: style,
            maxLines: 1,
            softWrap: false,
            overflow: .ellipsis,
            // One line's height whatever it says, as the panel's other
            // line: a glyph from a fallback font must not move the panel.
            strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
          ),
        ),
      ],
    );
  }
}

/// The newer of [here] — this tab's last run — and [lead] — the lead
/// tab's, as it told it — and whether it is the lead tab's.
(LastSyncSummary?, bool) newestRun(
  LastSyncSummary? here,
  LastSyncSummary? lead,
) {
  if (lead == null) return (here, false);
  if (here == null || lead.at.isAfter(here.at)) return (lead, true);
  return (here, false);
}

/// The live feed's state in a line, with its lamp — [elsewhere] says whose
/// it is when it is another tab's.
class _LiveLine extends StatelessWidget {
  const new({required this.live, this.elsewhere = ''});

  final LiveUpdatesStatus live;
  final String elsewhere;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (icon, tone) = switch (live.state) {
      LiveUpdatesState.connected => (LucideIcons.zap, AppTone.positive),
      LiveUpdatesState.connecting ||
      LiveUpdatesState.reconnecting => (LucideIcons.wifiOff, AppTone.caution),
      LiveUpdatesState.off => (LucideIcons.cloudOff, AppTone.neutral),
      LiveUpdatesState.refused => (LucideIcons.keyRound, AppTone.caution),
    };
    return Row(
      children: [
        Icon(icon, size: AppTokens.iconSm, color: colors.text(tone)),
        const SizedBox(width: AppTokens.spaceSm),
        Expanded(
          child: Text(
            '${live.description}$elsewhere',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.text(tone)),
          ),
        ),
      ],
    );
  }
}
