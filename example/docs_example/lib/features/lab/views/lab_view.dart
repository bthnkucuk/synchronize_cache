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
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/lab/widgets/experiment_card.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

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
    create: (_) => LabCubit(
      actions: session.labActions,
      sync: session.sync.service,
      network: session.sync.network,
      todos: session.todos,
      notes: session.notes,
    ),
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

/// Edge cases to trigger by hand, one card each — todo_advanced's Sync lab.
///
/// The automated scenarios prove the library behaves; this page lets you
/// *watch* it behave, which is a different kind of understanding. Every
/// card names what must not happen, because in sync that is usually the
/// interesting part: nothing is lost, nothing is sent twice, nothing gets
/// parked because the network was down.
final class const LabView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DI.session.value.session;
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

/// The nine experiments, as todo_advanced has them.
abstract final class _Experiments {
  static const count = 9;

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
        doThis: 'Arm it, then edit something and press Send now a few times.',
        youShouldSee:
            'The chip says "Waiting to retry" and the reason reads "Your '
            'sign-in has expired".',
        mustNotHappen:
            'The item must never become stuck: an expired token is the '
            'session\'s problem, not the item\'s.',
        armed: armed.failsWrites(401),
        control: arm(
          label: 'Arm 6 failing writes (401)',
          on: armed.failsWrites(401),
          arm: () => lab.failWrites(401),
          disarm: lab.stopFailingWrites,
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
            'Press one of the buttons, then edit the same item here and '
            'press Send now.',
        youShouldSee:
            'A todo opens the conflict dialog and waits for you. A note '
            'merges by itself — the sync log names which field came from '
            'which device.',
        mustNotHappen:
            'Neither version may be dropped silently, and a note must not '
            'stop to ask.',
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
        doThis: 'Press the button, then press Get changes.',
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
            'Both edits are accepted and the final text is the second one.',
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
            'Press the button: another device edits the first todo, then '
            'this device deletes it. Press Send now.',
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
    ];
  }
}
