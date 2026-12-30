import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/views/cases_lab_view.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/lab/widgets/experiment_card.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:url_launcher/url_launcher.dart';

/// `/app/lab`: the experiments — a pinned tab of the demo's window.
final class LabTab extends AppRoute with RequiresSignIn, DemoTab, RouteSeo {
  @override
  DemoSection get section => DemoSection.lab;

  @override
  Uri toUri() => appLocation(DemoRouteId.lab);

  @override
  String get title => 'Lab · Demo';

  @override
  String get description =>
      'Make the sync misbehave: arm an experiment, then use the demo '
      'normally and watch the chips on each row and the sync panel.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LabView();
}

/// Provides the page's [LabCubit] over [session], and shows what its
/// buttons came to — once, as the window's toasts.
final class LabScope extends StatelessWidget {
  const new({super.key, required this.session, required this.child});

  final Session session;
  final Widget child;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<LabCubit>(
    create: (context) {
      // The window's own device: the sign-in is its, wherever the reader is
      // by the time the slow sync lets it happen.
      final sessions = DeviceScope.read(context).session;
      return LabCubit(
        actions: session.labActions,
        sync: session.sync.service,
        network: session.sync.network,
        todos: session.todos,
        notes: session.notes,
        signInAgain: sessions.signInAgain,
      );
    },
    child: BlocSignalListener<LabCubit, LabState>(
      listenWhen: (previous, current) =>
          current.message != null && current.message != previous.message,
      listener: (context, state) {
        state.message?.showToast(context);
        context.read<LabCubit>().clearMessage();
      },
      child: child,
    ),
  );
}

/// Edge cases to trigger by hand, one card each — the earlier demo's Sync lab.
///
/// The automated scenarios prove the library behaves; this page lets you
/// *watch* it behave, which is a different kind of understanding. Every
/// card names what must not happen, because in sync that is usually the
/// interesting part: nothing is lost, nothing is sent twice, nothing gets
/// parked because the network was down.
final class const LabView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return LabScope(
      session: session,
      child: BlocSignalBuilder<LabCubit, LabState>(
        builder: (context, state) {
          final rows = <Widget>[
            const AppSectionHeader(
              eyebrow: 'Lab',
              title: 'Make the sync misbehave',
              subtitle:
                  'Arm an experiment, then use the app normally and watch the '
                  'chips on each row and the sync panel.',
            ),
            const _Cases(),
            const _TwoDevices(),
            const _Tables(),
            const _Automated(),
            const AppSectionHeader(
              title: 'Experiments',
              count: _Experiments.count,
              dense: true,
            ),
            ..._Experiments.cards(context, state),
          ];
          return SuperListView.separated(
            padding: const .fromLTRB(
              AppTokens.spaceMd,
              AppTokens.spaceMd,
              AppTokens.spaceMd,
              AppTokens.space2xl,
            ),
            itemCount: rows.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: AppTokens.spaceMd),
            itemBuilder: (context, index) => rows[index],
          );
        },
      ),
    );
  }
}

/// The catalogue of cases: every feature of the sync packages, one runnable
/// example each — what `docs/cases.md` walks through — in a tab of its
/// own.
class _Cases extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return AppCard(
      tone: AppTone.accent,
      onTap: () => unawaited(DemoTabs.open(CasesLabRoute())),
      semanticLabel: 'Open the cases',
      child: Row(
        crossAxisAlignment: .start,
        children: [
          const Icon(LucideIcons.libraryBig),
          const SizedBox(width: AppTokens.spaceSmPlus),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  'Cases — every feature, one runnable example',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.stickerInk,
                  ),
                ),
                const SizedBox(height: AppTokens.space2xs),
                Text(
                  'One table per conflict strategy, paging, retries, live '
                  'updates, search: each case runs here, and the sync log '
                  'tells what happened, field by field.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.stickerInk,
                  ),
                ),
              ],
            ),
          ),
          const Icon(LucideIcons.chevronRight),
        ],
      ),
    );
  }
}

/// Two devices on one page: another device's window beside this one — its
/// own databases, its own sync, the same server — to watch a change made
/// on one arrive on the other. What a second browser tab on `?device=B`
/// does too, on one page (experiment 18 is the other way round: this
/// device in two tabs).
class _TwoDevices extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final windows = DI.coordinator.module.windows;
    return ListenableBuilder(
      listenable: windows,
      builder: (context, _) {
        final here = DeviceScope.of(context);
        final next = windows.nextDevice;
        final others = [
          for (final window in windows.all)
            if (!identical(window, here)) window.device.label,
        ];
        return AppCard(
          key: const ValueKey('two devices'),
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              Row(
                crossAxisAlignment: .start,
                children: [
                  const Icon(LucideIcons.monitorSmartphone),
                  const SizedBox(width: AppTokens.spaceSmPlus),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          'Two devices on this page',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppTokens.space2xs),
                        Text(
                          'Open another device beside this one and sign in '
                          'there as ${here.session.value.userId ?? 'you'}: '
                          'add or tick a todo in one window, and with live '
                          'updates on it is in the other within a second — '
                          'its sync panel says from which device, and how '
                          'long it took. Each window is a device: its own '
                          'databases, its own sync and connection switch, '
                          'the same server. (A second browser tab on '
                          '?device=B is a device too.)',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceSmPlus),
              LabButtons(
                children: [
                  if (next != null)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          unawaited(DemoWindowsView.openNext(DI.coordinator)),
                      icon: const Icon(LucideIcons.plus),
                      label: Text('Open ${next.label} beside this one'),
                    )
                  else
                    Text(
                      'Three devices are open: close one to open another.',
                      style: theme.textTheme.bodySmall,
                    ),
                  if (others.isNotEmpty)
                    Text(
                      'Open beside this one: ${others.join(', ')}',
                      style: AppTypography.of(context).data,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Every synced table, row by row — the Tables page, in a tab of its own.
class _Tables extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      onTap: () => unawaited(TablesTab.open()),
      semanticLabel: 'Open the tables',
      child: Row(
        crossAxisAlignment: .start,
        children: [
          const Icon(LucideIcons.table2),
          const SizedBox(width: AppTokens.spaceSmPlus),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  'Tables — every synced table, row by row',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: AppTokens.space2xs),
                Text(
                  'The strategy tables and the ones for the other features — '
                  'foreign keys, batches, partial updates: each row with its '
                  'chip, what the server holds, and what the last sync did '
                  'to it.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.of(context).inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const Icon(LucideIcons.chevronRight),
        ],
      ),
    );
  }
}

/// The three pages that check by themselves — each in a tab of its own.
class _Automated extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    Widget page({
      required IconData icon,
      required String title,
      required String text,
      required DemoItemTab tab,
    }) => AppCard(
      onTap: () => unawaited(DemoTabs.open(tab)),
      semanticLabel: 'Open $title',
      child: Row(
        crossAxisAlignment: .start,
        children: [
          Icon(icon),
          const SizedBox(width: AppTokens.spaceSmPlus),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: AppTokens.space2xs),
                Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const Icon(LucideIcons.chevronRight),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'These run by themselves, each as a user made up for it on a '
          'scratch database, and report pass or fail — nothing of yours is '
          'touched. The experiments below are the opposite: you drive them, '
          'on your real data.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceSmPlus),
        page(
          icon: LucideIcons.refreshCw,
          title: 'Sync scenarios',
          text:
              'The engine against the backend: conflicts, outages, a '
              'poisoned row, two devices — each a PASS or a FAIL, with the '
              'evidence.',
          tab: SyncLabRoute(),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        page(
          icon: LucideIcons.database,
          title: 'Search lab',
          text:
              'Fill the index with up to a hundred thousand rows, time one '
              'write, repair the index — and the search scenarios.',
          tab: SearchLabRoute(),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        page(
          icon: LucideIcons.users,
          title: 'Users lab',
          text:
              'Several users on one device: whose data is whose, what waits '
              'for its user, and what a switch costs.',
          tab: UsersLabRoute(),
        ),
      ],
    );
  }
}

/// The nine experiments of the earlier demo, and nine more — the edge cases
/// of the app review of 2026-09-28 (#8), each with the scenario that checks
/// it by itself: E1, E2, E5, E13, E15, E12, E11 and E22 on the Sync
/// scenarios page, U6 on the Users lab's.
abstract final class _Experiments {
  static const count = 18;

  static List<Widget> cards(BuildContext context, LabState state) {
    final lab = context.read<LabCubit>();
    final armed = state.armed;
    // A button of the lab shows its own work in place, and waits while
    // another one's runs — both only once they last ([AppBusyButton]).
    Widget button(
      Future<void> Function() action,
      String label, {
      required bool filled,
    }) => AppBusyButton(
      key: ValueKey(label),
      onPressed: action,
      blocked: state.busy,
      builder: (context, onPressed, busy) {
        final child = AppButtonProgress(busy: busy, child: Text(label));
        return filled
            ? FilledButton.tonal(onPressed: onPressed, child: child)
            : OutlinedButton(onPressed: onPressed, child: child);
      },
    );
    Widget tonal(Future<void> Function() action, String label) =>
        button(action, label, filled: true);
    Widget outlined(Future<void> Function() action, String label) =>
        button(action, label, filled: false);
    Widget arm({
      required String label,
      required bool on,
      required Future<void> Function() arm,
      required Future<void> Function() disarm,
    }) => LabButtons(
      children: [if (on) outlined(disarm, 'Disarm') else tonal(arm, label)],
    );

    return [
      ExperimentCard(
        key: const ValueKey('experiment 1'),
        number: 1,
        title: 'No connection',
        doThis:
            'Switch the connection off, then add or edit a todo and press '
            'Send now.',
        youShouldSee:
            'The item is chipped "Only on this device" or "Changes not sent '
            'yet", then "Waiting to retry" once Send now has tried; the '
            'pending count grows, and the reason says "No connection to the '
            'server". Live updates say they are reconnecting, and no sign-in '
            'or attachment download gets out either — only these buttons do: '
            'they are the other device. Switch the connection back on and '
            'press Send now: everything goes.',
        mustNotHappen:
            'Nothing may be lost, and attempts must stay at 0 — a dead '
            'network is not the item\'s fault, so it must never become '
            'stuck.',
        armed: !state.online,
        // A list tile inks on the nearest Material: its own, over the card.
        control: Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            contentPadding: .zero,
            value: !state.online,
            onChanged: (off) => lab.setOnline(online: !off),
            title: Text(
              state.online ? 'Connection is on' : 'Connection is off',
            ),
          ),
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 2'),
        number: 2,
        title: 'Sign-in expired (401)',
        doThis:
            'Arm it, then edit something and press Send now a few times. '
            'Or, with live updates on, "Refuse the live feed": the server '
            'refuses the feed\'s next connection as it refuses a sign-in it '
            'forgot (4401) — its other answers are as always — and the feed '
            'is dropped, so it connects again.',
        youShouldSee:
            'The chip says "Waiting to retry" and the reason reads "Your '
            'sign-in has expired". After "Refuse the live feed", a second '
            'later the sync log says the server refused the sign-in, then '
            '"the sign-in expired — signing in again", and "Live updates '
            'connected" at once — not after another wait.',
        mustNotHappen:
            'The item must never become stuck: an expired token is the '
            'session\'s problem, not the item\'s. Live updates must not stay '
            'refused, retrying the old token.',
        armed: armed.failsWrites(401),
        control: LabButtons(
          children: [
            if (armed.failsWrites(401))
              outlined(lab.stopFailingWrites, 'Disarm')
            else
              tonal(() => lab.failWrites(401), 'Arm 6 failing writes (401)'),
            outlined(lab.refuseFeed, 'Refuse the live feed'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 3'),
        number: 3,
        title: 'Server down (503)',
        doThis: 'Arm it, then edit something and press Send now.',
        youShouldSee:
            'The chip says "Waiting to retry" and the reason reads "The '
            'server is having trouble (HTTP 503)".',
        mustNotHappen:
            'Attempts must stay at 0 and the queue must survive — an outage '
            'must not eat anybody\'s work.',
        armed: armed.failsWrites(503),
        control: arm(
          label: 'Arm 6 failing writes (503)',
          on: armed.failsWrites(503),
          arm: () => lab.failWrites(503),
          disarm: lab.stopFailingWrites,
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 4'),
        number: 4,
        title: 'The server rejects one item (422)',
        doThis:
            'Poison the first todo, then edit it and press Send now five '
            'times. Edit a different todo in between.',
        youShouldSee:
            'After five attempts only the poisoned todo is "Stuck", with the '
            'server\'s message. Retry and Discard change both work from its '
            'chip.',
        mustNotHappen:
            'Everything else must keep syncing — one bad item may not block '
            'the queue.',
        armed: armed.poisonedId != null,
        control: LabButtons(
          children: [
            if (armed.poisonedId == null)
              tonal(lab.poisonFirstTodo, 'Poison the first todo')
            else
              outlined(lab.stopFailingWrites, 'Stop rejecting it'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 5'),
        number: 5,
        title: 'Edited on another device',
        doThis:
            'With live updates off (the sync panel): press one of the '
            'buttons, then edit the same item here and press Send now.',
        youShouldSee:
            'A todo opens the conflict dialog and waits for you. A note '
            'merges by itself — the sync log names which field came from '
            'which device.',
        mustNotHappen:
            'Neither version may be dropped silently, and a note must not '
            'stop to ask. (With live updates on, the other device\'s change '
            'is pulled within a second, and the edit here meets no '
            'conflict: that is live updates working.)',
        control: LabButtons(
          children: [
            tonal(lab.editFirstTodoElsewhere, 'Another device edits a todo'),
            tonal(lab.editFirstNoteElsewhere, 'Another device edits a note'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 6'),
        number: 6,
        title: 'Deleted on another device',
        doThis:
            'With live updates off (the sync panel): press the button, then '
            'press Get changes. (On, the delete arrives by itself within a '
            'second.)',
        youShouldSee:
            'The item disappears from this device — the pull brought a '
            'tombstone, not an empty answer.',
        mustNotHappen:
            'It must not quietly stay in the list, and it must not come '
            'back at the next sync.',
        control: LabButtons(
          children: [
            tonal(
              lab.deleteFirstTodoElsewhere,
              'Another device deletes a todo',
            ),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 7'),
        number: 7,
        title: 'Two quick edits before a sync',
        doThis:
            'Press the button: it edits the first todo twice in a row '
            'without syncing in between, then sends.',
        youShouldSee:
            'The two edits are one change in the outbox — an edit is folded '
            'into the one that waits — and one request carries the second: '
            'the final text is the second one.',
        mustNotHappen:
            'You must never conflict with yourself — the app stamps a new '
            'updatedAt on every edit, but the base it sends is the version '
            'the server gave back.',
        control: LabButtons(
          children: [tonal(lab.twoQuickEdits, 'Edit twice, then send')],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 8'),
        number: 8,
        title: 'Slow server',
        doThis: 'Arm it, then press Sync now and keep using the app.',
        youShouldSee:
            'The app stays usable while the request waits. The server '
            'answers after 6 s — inside the transport\'s 10 s timeout — and '
            'the sync finishes; a server slower than that is given up on, '
            'and the change waits to retry.',
        mustNotHappen:
            'The UI must not freeze, and sync must not hang forever.',
        armed: armed.delaysSync,
        control: arm(
          label: 'Make the next request take 6 s',
          on: armed.delaysSync,
          arm: lab.delayNextRequest,
          // The delay, not the failing writes.
          disarm: lab.stopDelaying,
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 9'),
        number: 9,
        title: 'Delete here what another device just edited',
        doThis:
            'With live updates off (the sync panel): press the button — '
            'another device edits the first todo, then this device deletes '
            'it. Press Send now.',
        youShouldSee:
            'The conflict dialog asks whether to delete anyway or keep the '
            'other device\'s version. Notes answer this one by themselves: '
            'the edit wins and the note comes back.',
        mustNotHappen:
            'The delete must not go through silently, and it must not sit '
            'in the queue forever without ever asking.',
        control: LabButtons(
          children: [
            tonal(lab.deleteWhatWasEdited, 'Edit elsewhere, delete here'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 10'),
        number: 10,
        title: 'Offline: made, edited and deleted before a sync',
        doThis:
            'Press the button: it switches the connection off, then makes a '
            'todo, edits it and deletes it. Its sheet opens: switch the '
            'connection on (experiment 1) and press Send now.',
        youShouldSee:
            'Two operations wait for it: the creation — with the edit folded '
            'into it, since it had not left yet — and the delete. Send now '
            'sends them in that order, a PUT and then a DELETE, and the todo '
            'is deleted on the server too (the sync log has both lines).',
        mustNotHappen:
            'The delete going before the creation, or the edit costing a '
            'request of its own.',
        control: LabButtons(
          children: [
            tonal(() async {
              final id = await lab.createEditDeleteOffline();
              if (id == null) return;
              await DI.coordinator.push(
                ItemSyncSheetRoute(kind: 'todos', id: id),
              );
            }, 'Make, edit and delete offline'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 11'),
        number: 11,
        title: 'Edit here what another device deleted',
        doThis:
            'With live updates off (the sync panel): press a button — '
            'another device deletes the first todo, or note, and this device '
            'edits it. Press Send now.',
        youShouldSee:
            'A todo asks "Edited here, deleted elsewhere": bring it back — '
            'with your version, or a merge — or let it go. A note answers by '
            'itself: an edit beats a delete, the note comes back with your '
            'edit, and the sync log says it had been deleted.',
        mustNotHappen:
            'The edit vanishing into the deleted item, or the item coming '
            'back without a word.',
        control: LabButtons(
          children: [
            tonal(lab.editWhatWasDeletedElsewhere, 'For a todo'),
            tonal(lab.editNoteWhatWasDeletedElsewhere, 'For a note'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 12'),
        number: 12,
        title: 'Two devices, two fields',
        doThis:
            'With live updates off (the sync panel): press the button — '
            'another device changes the first todo\'s priority, this device '
            'its title. Press Send now.',
        youShouldSee:
            'The question shows both changes — the title changed here, the '
            'priority there. Merge keeps both. (Notes do that by themselves: '
            'try experiment 5.)',
        mustNotHappen:
            'Either change lost without the question; "Use local" is the '
            'answer that puts the other device\'s priority back.',
        control: LabButtons(
          children: [
            tonal(lab.differentFieldsOnTwoDevices, 'Edit on both devices'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 13'),
        number: 13,
        title: 'A burst of edits',
        doThis:
            'Press the button: it switches "send right after every change" on '
            'and edits the first todo five times in a row.',
        youShouldSee:
            'One request for the five: the sync log has one "upsert todos" '
            'line, and the server has the fifth title. The outbox folded '
            'each edit into the one waiting for its 250 ms.',
        mustNotHappen: 'Five requests, or an edit lost on the way.',
        control: LabButtons(
          children: [tonal(lab.burstOfEdits, 'Edit five times')],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 14'),
        number: 14,
        title: 'A change elsewhere while a push is under way',
        doThis:
            'With live updates on and two todos synced, press the button: '
            'the server is slowed down for the push of an edit of the first '
            'todo, and meanwhile another device changes the second.',
        youShouldSee:
            'About three seconds later the push is through, and right after '
            'it the second todo\'s new priority arrives by itself: the wake '
            'the server sent waited for the push, and then pulled.',
        mustNotHappen:
            'The change waiting for the next sync: a wake that joined a push '
            'which does not pull.',
        control: LabButtons(
          children: [
            tonal(lab.wakeDuringPush, 'Push slowly, change elsewhere'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 15'),
        number: 15,
        title: 'Sign in again while a slow sync runs',
        doThis:
            'Press the button: the server is slowed down, a todo is made, a '
            'sync starts, and you are signed in again while it runs — your '
            'session closes and opens anew, the same user.',
        youShouldSee:
            'The new session waits for the sync under way — about six '
            'seconds, the server\'s time — and then opens with the todo in '
            'the list; the todo reached the server once.',
        mustNotHappen:
            'Waiting half a minute; the todo lost, or sent twice; another '
            'user signed in.',
        control: LabButtons(
          children: [
            tonal(
              lab.signInAgainDuringSlowRun,
              'Sync slowly and sign in again',
            ),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 16'),
        number: 16,
        title: 'Many rows from another device',
        doThis:
            'Press the first button: another device writes '
            '${LabCubit.manyRows} todos. Press Get changes. The second '
            'button takes them away again.',
        youShouldSee:
            'The pull reads them ${SyncService.pageSize} at a time — a '
            'request per page, each after the one before — and the sync log '
            'says every page. After the second button, Get changes takes '
            'them off this device.',
        mustNotHappen:
            'A pull that stops after its first page, or a row twice.',
        control: LabButtons(
          children: [
            tonal(lab.writeManyElsewhere, 'Write ${LabCubit.manyRows}'),
            outlined(lab.deleteManyElsewhere, 'Delete them'),
          ],
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 17'),
        number: 17,
        title: 'This device\'s clock is off',
        doThis:
            'Switch the engine\'s clock a week ahead, then press Sync now; '
            'switch it back when you are done. (The server\'s clock cannot '
            'be moved: the backend has no hook for it.)',
        youShouldSee:
            'The sync log says a full resync starts: the engine reads the '
            'time through SyncConfig.clock, and a week has gone by since the '
            'last one. Conflicts still come from the server\'s versions: '
            'edit a todo here after experiment 5, and it is asked.',
        mustNotHappen:
            'The device\'s clock deciding which edit wins: that is the '
            'server\'s version, never the time on a device.',
        armed: state.clockAhead,
        // A list tile inks on the nearest Material: its own, over the card.
        control: Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            contentPadding: .zero,
            value: state.clockAhead,
            onChanged: (ahead) => lab.setClockAhead(ahead: ahead),
            title: Text(
              state.clockAhead
                  ? 'The engine\'s clock is a week ahead'
                  : 'The engine\'s clock is the device\'s',
            ),
          ),
        ),
      ),
      ExperimentCard(
        key: const ValueKey('experiment 18'),
        number: 18,
        title: 'Two tabs of this device',
        doThis:
            'Open the demo in a second tab of this browser — the button — '
            'and add a todo in one of them.',
        youShouldSee:
            'It is in the other tab at once: the tabs share this device\'s '
            'database. One of them runs the sync — the first — and the other '
            'says so in its sync panel: its changes and its buttons ask the '
            'first tab to send, and a conflict is asked there only. Close '
            'the first tab: the other one runs the sync from then on.',
        mustNotHappen:
            'A change sent twice, or a conflict asked in both tabs and '
            'answered twice — two forced sends of one change.',
        control: LabButtons(
          children: [
            outlined(
              () async => launchUrl(Uri.base, webOnlyWindowName: '_blank'),
              'Open a second tab',
            ),
          ],
        ),
      ),
    ];
  }
}
