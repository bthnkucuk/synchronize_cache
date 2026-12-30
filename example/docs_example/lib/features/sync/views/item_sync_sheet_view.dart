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
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/clock_cubit.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync/widgets/item_sync_state_builder.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/todos/:id/sync`, `/app/notes/:id/sync`: "What happens next?" for
/// one item — where it stands between this device and the server, why, and
/// when it will be sent — a sheet over the demo's window, opened by the
/// item's chip.
final class ItemSyncSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  new({required this.kind, required this.id});

  /// `todos` or `notes`.
  final String kind;
  final String id;

  @override
  List<Object?> get props => [kind, id];

  @override
  String get sheetName => 'ItemSyncSheet';

  /// Opened by its URL, over the item's tab.
  @override
  AppRoute get parent =>
      kind == 'notes' ? NoteDetailRoute(id: id) : TodoDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(
    kind == 'notes' ? DemoRouteId.noteSync : DemoRouteId.todoSync,
    pathParameters: {'id': id},
  );

  /// Closes the sheet, puts the stuck changes back in the queue and sends
  /// them: how that went is the sync's message, which the window shows.
  Future<void> retry(AppCoordinator coordinator, SyncService sync) async {
    await coordinator.pop();
    await sync.retryStuck();
    try {
      await sync.sendNow();
    } on Object {
      // The run said how it failed, in the sync's message.
    }
  }

  /// "Discard change": the confirm, over this sheet, which stays under it
  /// — and shows where the item stands once the dialog has answered. Never
  /// in its place: a replaced sheet is dropped by the navigator in one
  /// frame, a moment after the dialog came in.
  Future<void> discard(AppCoordinator coordinator) =>
      coordinator.push(SyncDiscardDialogRoute());

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return ItemSyncSheetView(route: this, session: session);
  }
}

/// The item's state and its explanation, why the last attempt failed, when
/// it will go out, and its queued operations — Retry and Discard for a
/// stuck one.
final class ItemSyncSheetView extends StatelessWidget {
  const new({super.key, required this.route, required this.session});

  final ItemSyncSheetRoute route;
  final Session session;

  /// The item's title, as it changes.
  Stream<String?> _title() => route.kind == 'notes'
      ? session.notes.watchById(route.id).map((note) => note?.title)
      : session.todos.watchById(route.id).map((todo) => todo?.title);

  @override
  Widget build(BuildContext context) {
    final sync = session.sync.service;
    return BlocSignalProvider<ClockCubit>(
      create: (_) => ClockCubit(),
      // Tracks the item itself: the sheet may outlive the row that opened
      // it, when a sync takes the row out of the list below.
      child: ItemSyncStateBuilder(
        store: session.sync.itemStates,
        kind: route.kind,
        id: route.id,
        builder: (context, state) => StreamBuilder<String?>(
          stream: _title(),
          builder: (context, title) =>
              BlocSignalBuilder<SyncService, SyncServiceState>(
                bloc: sync,
                builder: (context, syncState) {
                  final now = context.value<ClockCubit, DateTime>();
                  return AppSheetLayout(
                    title: 'What happens next?',
                    subtitle:
                        '${title.data ?? route.id} · '
                        '${route.kind == 'notes' ? 'note' : 'todo'}',
                    body: _Story(
                      state: state,
                      when: whenSentence(sync, syncState, state, now),
                    ),
                    actions: [
                      if (state.status == ItemSyncStatus.stuck) ...[
                        OutlinedButton.icon(
                          onPressed: () =>
                              unawaited(route.discard(DI.coordinator)),
                          icon: const Icon(LucideIcons.trash2),
                          label: const Text('Discard change'),
                        ),
                        FilledButton.icon(
                          onPressed: () =>
                              unawaited(route.retry(DI.coordinator, sync)),
                          icon: const Icon(LucideIcons.rotateCw),
                          label: const Text('Retry'),
                        ),
                      ],
                    ],
                  );
                },
              ),
        ),
      ),
    );
  }

  /// The one sentence the sheet is for: when does this actually leave?
  ///
  /// A send that failed for a reason that is not the item's is tried again
  /// by the engine itself while "send right after every change" is on — at
  /// the time it scheduled ([QueuedOperation.nextAttemptAt]). "About 250 ms
  /// after your last edit" is what a change that was never sent waits for.
  static String whenSentence(
    SyncService sync,
    SyncServiceState syncState,
    ItemSyncState state,
    DateTime now,
  ) {
    if (state.isSynced) {
      return 'Nothing is waiting — it is already on the server.';
    }
    if (state.status == ItemSyncStatus.conflict) {
      return 'Nothing will be sent until you answer the conflict.';
    }
    if (state.status == ItemSyncStatus.stuck) {
      return 'It will not be tried again on its own. Retry puts it back in '
          'the queue; Discard change throws it away.';
    }
    final retryAt = [for (final op in state.operations) ?op.nextAttemptAt]
        .firstOrNull;
    final tried = state.operations.any(
      (op) => op.lastTriedAt != null || op.lastError != null,
    );
    final parts = <String>[
      if (syncState.pushOnChange && retryAt != null)
        'the last attempt failed, and the engine tries it again by itself at '
            '${_time(retryAt)}'
            '${retryAt.isAfter(now) ? ' (in ${formatCountdown(retryAt.difference(now))})' : ''}'
      else if (syncState.pushOnChange && !tried)
        'Send right after every change is on, so it goes out about '
            '${sync.pushDebounce.inMilliseconds} ms after your last edit',
      if (sync.timeUntilNextAutoSync(now) case final remaining?)
        'the next automatic sync is in ${formatCountdown(remaining)} '
            '(${describeInterval(syncState.autoSync.interval)})',
    ];
    if (parts.isEmpty) {
      return 'Automatic sync is off and ${syncState.pushOnChange ? 'the next '
                    'change sends it again' : 'changes are not sent as they are '
                    'made'}, so this stays on this device until you press Send '
          'now in the sync panel, or the app catches up: back on screen, the '
          'network back.';
    }
    final sentence = parts.join('; ');
    return '${sentence[0].toUpperCase()}${sentence.substring(1)}. Send now '
        'does it at once.';
  }

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }
}

class _Story extends StatelessWidget {
  const new({required this.state, required this.when});

  final ItemSyncState state;
  final String when;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reason = state.reason;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(state.status.label, style: theme.textTheme.titleMedium),
        const SizedBox(height: AppTokens.spaceXs),
        Text(state.status.explanation, style: theme.textTheme.bodyMedium),
        if (reason != null) ...[
          const SizedBox(height: AppTokens.spaceSmPlus),
          AppCallout(
            tone: reason.environmental ? AppTone.caution : AppTone.negative,
            title: 'Last attempt: ${reason.words}',
            child: Text(
              reason.environmental
                  ? "That is not this item's fault, so it was not counted as "
                        'an attempt.'
                  : 'It counts against the retry budget of this item.',
            ),
          ),
        ],
        const SizedBox(height: AppTokens.spaceMd),
        Text('When will it be sent?', style: theme.textTheme.titleSmall),
        const SizedBox(height: AppTokens.spaceXs),
        Text(when, style: theme.textTheme.bodyMedium),
        if (state.operations.isNotEmpty) ...[
          const SizedBox(height: AppTokens.spaceLg),
          AppSectionHeader(
            title: 'Queued operations',
            count: state.operations.length,
            dense: true,
          ),
          const SizedBox(height: AppTokens.spaceSm),
          for (final (index, op) in state.operations.indexed)
            Padding(
              key: ValueKey(op.opId),
              padding: const .only(bottom: AppTokens.spaceSm),
              child: _Operation(
                op: op,
                maxTryCount: state.maxTryCount,
                // A creation waits before it: the server has never seen
                // this row, whatever version this one's base says.
                afterCreation: state.operations
                    .take(index)
                    .any((earlier) => earlier.baseUpdatedAt == null),
              ),
            ),
        ],
      ],
    );
  }
}

class _Operation extends StatelessWidget {
  const new({
    required this.op,
    required this.maxTryCount,
    this.afterCreation = false,
  });

  final QueuedOperation op;
  final int maxTryCount;

  /// Whether a creation of the same row waits before it: then its base is
  /// the version that creation will make, never a server version — a
  /// delete queued behind a creation said "based on the server version of
  /// 10:48:34", right under "based on nothing — the server has never seen
  /// this row" (QA 2026-09-28 F13).
  final bool afterCreation;

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = AppTypography.of(context).data;
    final changed = op.changedFields;
    final lastTried = op.lastTriedAt;
    final base = op.baseUpdatedAt;
    final error = op.lastError;
    return AppCard(
      raised: false,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(op.typeLabel, style: theme.textTheme.titleSmall),
              ),
              Text('attempts ${op.tryCount} of $maxTryCount', style: data),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            'queued ${_time(op.queuedAt)}'
            '${lastTried == null ? '' : ', last tried ${_time(lastTried)}'}',
            style: data,
          ),
          Text(
            base == null
                ? 'based on nothing — the server has never seen this row'
                : afterCreation
                ? 'based on the version the creation above makes — the '
                      'server has not seen this row yet'
                : 'based on the server version of ${_time(base)}',
            style: data,
          ),
          if (changed != null && changed.isNotEmpty)
            Text('changed: ${changed.join(', ')}', style: data),
          if (error != null) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.of(context).text(AppTone.negative),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
