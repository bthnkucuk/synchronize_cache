import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo's tabs — ire's `MainTabLayout`: the layout of the tabs' indexed
/// path; every tab route says `layout => DemoTabsLayout`.
final class DemoTabsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => DemoLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoTabs;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DemoTabsView();
}

/// A tab of the demo — ire's `<Feature>Tab`: its layout is the tabs'.
///
/// zenrouter's navigate reaches a tab through its layouts, and brings the
/// tabs' layout to the top of the demo's stack — moved above a page pushed
/// over the tabs, not put in its place (`pushOrMoveToTop`). In the app a tab
/// is chosen from the strip of tabs, which only shows with nothing over the
/// tabs. Opened from its URL — the browser's back from a todo to the todos,
/// a link, a second tap on the demo's destination — the tab closes what
/// lies over the tabs first ([RouteDeepLink], [DeeplinkStrategy.custom]),
/// then zenrouter navigates to it.
mixin DemoTab on AppRoute implements RouteDeepLink {
  @override
  Type? get layout => DemoTabsLayout;

  @override
  DeeplinkStrategy get deeplinkStrategy => DeeplinkStrategy.custom;

  @override
  Future<void> deeplinkHandler(
    covariant AppCoordinator coordinator,
    Uri uri,
  ) async {
    final demo = coordinator.module.demoPath;
    if (demo.stack.any((route) => route is DemoTabsLayout)) {
      while (demo.activeRoute is! DemoTabsLayout) {
        if (await demo.pop() != true) return;
      }
    }
    await coordinator.navigate(this);
  }
}

/// The demo's tabs — todos, notes, search, the lab, the sync log — inside
/// the site's frame, ire's `MainTabView`: a strip of the tabs over an
/// [IndexedStack] of the tab routes, so every tab keeps its state while
/// another is on screen. The site's masthead carries the sync status and
/// the user.
///
/// A switch of user rebuilds the tabs from nothing: they are keyed by the
/// session, so no screen keeps the previous user's rows.
final class const DemoTabsView({super.key}) extends StatelessWidget {
  /// The tabs' names and icons, in the tab stack's order.
  static const tabs = [
    ('Todos', LucideIcons.listChecks),
    ('Notes', LucideIcons.stickyNote),
    ('Search', LucideIcons.search),
    ('Lab', LucideIcons.flaskConical),
    ('Sync log', LucideIcons.history),
  ];

  @override
  Widget build(BuildContext context) {
    final coordinator = DI.coordinator;
    final demoTabs = coordinator.module.demoTabs;
    return BlocSignalBuilder<SessionCubit, SessionState>(
      bloc: DI.session,
      buildWhen: (previous, current) =>
          !identical(previous.session, current.session),
      builder: (context, state) => ListenableBuilder(
        listenable: demoTabs,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TabStrip(
              selected: demoTabs.activeIndex,
              onSelected: (index) => unawaited(demoTabs.goToIndexed(index)),
            ),
            Expanded(
              child: KeyedSubtree(
                key: ObjectKey(state.session),
                child: IndexedStack(
                  index: demoTabs.activeIndex,
                  children: [
                    for (final route in demoTabs.stack)
                      route.build(coordinator, context),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Which device this is, and the tabs as chips — the selected one the
/// yellow sticker.
class _TabStrip extends StatelessWidget {
  const _TabStrip({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.rule, width: AppTokens.hairline),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceMd,
          vertical: AppTokens.spaceSm,
        ),
        child: Row(
          children: [
            AppStamp(DI.device.label, icon: LucideIcons.smartphone),
            const SizedBox(width: AppTokens.spaceMd),
            for (final (index, (label, icon)) in DemoTabsView.tabs.indexed) ...[
              if (index > 0) const SizedBox(width: AppTokens.spaceSm),
              ChoiceChip(
                key: ValueKey(label),
                avatar: Icon(icon),
                label: Text(label),
                selected: index == selected,
                onSelected: (_) => onSelected(index),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
