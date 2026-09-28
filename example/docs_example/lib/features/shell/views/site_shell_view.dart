import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_search_view.dart';
import 'package:docs_example/features/shell/widgets/theme_mode_button.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:zenrouter/zenrouter.dart';

/// The frame around every section — ire's `MainTabLayout`: the layout of
/// the site's branched path, which [SiteShellView] draws around the section
/// on screen.
final class SiteShellLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.sections;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SiteShellView(body: buildPath(coordinator));
}

/// The site's frame, built by its layout route — ire's `MainTabView`: the
/// masthead with the logo, the sections (Home, Docs, App, Logs) on a rail or
/// a bottom bar, and [body], the section on screen.
///
/// Which section is selected is the router's — the branch that is active —
/// so the browser's back button moves the selection too; a tap opens the
/// section through the coordinator. Every section lays out its own columns
/// and gets the whole width: the landing page, the docs, the log — and the
/// demo, which is a window of its own that stops at its own width. The
/// masthead is the one app bar of every screen: its search slot holds the
/// docs' search where the window has no room for their sidebar — the
/// site's search, later — and the docs bring their contents there too.
/// Nothing of the demo is in it: the demo's device, user and sync status
/// are in its window's title bar.
///
/// While the demo's window is maximized and on screen, the masthead and the
/// site's navigation step aside and the window fills the viewport.
///
/// One tree at every width: the frame's chrome — the rail or the bottom
/// bar — changes around [body], which keeps its place and its key. A
/// resize, a phone turned sideways, a maximized window keep the sections'
/// navigators, the routes pushed on them and what was typed.
final class SiteShellView extends StatelessWidget {
  const new({super.key, required this.body});

  /// The branched path of the sections: their navigators, one on screen.
  final Widget body;

  static const _destinations = [
    AppDestination(
      label: 'Home',
      icon: Icon(LucideIcons.house),
      selectedIcon: Icon(LucideIcons.house),
    ),
    AppDestination(
      label: 'Docs',
      icon: Icon(LucideIcons.bookOpen),
      selectedIcon: Icon(LucideIcons.bookOpenText),
    ),
    AppDestination(
      label: 'App',
      icon: Icon(LucideIcons.listChecks),
      selectedIcon: Icon(LucideIcons.listChecks),
    ),
    AppDestination(
      label: 'Logs',
      icon: Icon(LucideIcons.scrollText),
      selectedIcon: Icon(LucideIcons.scrollText),
    ),
  ];

  /// The key of the section's slot, the same at every width.
  static const _sectionKey = ValueKey('section');

  @override
  Widget build(BuildContext context) {
    final coordinator = DI.coordinator;
    final module = coordinator.module;
    return BlocSignalBuilder<DemoWindowCubit, DemoWindowState>(
      bloc: DI.demoWindow,
      builder: (context, window) => ListenableBuilder(
        listenable: Listenable.merge([
          module.sections,
          module.docsPath,
          module.demoPath,
        ]),
        builder: (context, _) => _frame(context, coordinator, window),
      ),
    );
  }

  Widget _frame(
    BuildContext context,
    AppCoordinator coordinator,
    DemoWindowState window,
  ) {
    final module = coordinator.module;
    final section = coordinator.section;
    final size = AppWindowSize.of(context);
    final phone = size == AppWindowSize.compact;
    final selected = module.sections.activeIndex;
    void open(int index) =>
        unawaited(coordinator.openSection(AppSection.values[index]));

    // The demo's window fills the viewport while it is maximized and on
    // screen — not over the sign-in, which is a page of the site.
    final maximized =
        window.maximized &&
        section == AppSection.demo &&
        module.demoPath.stack.any((route) => route is DemoTabsLayout);
    final docsActions =
        section == AppSection.docs && !AppDocsColumns.of(context).showsSidebar;
    return Scaffold(
      appBar: maximized
          ? null
          : AppMasthead(
              title: const AppLogo(),
              search: docsActions
                  ? IconButton(
                      tooltip: 'Search the docs',
                      icon: const Icon(LucideIcons.search),
                      onPressed: () => unawaited(_search(coordinator)),
                    )
                  : null,
              actions: [
                if (docsActions)
                  IconButton(
                    tooltip: 'Contents',
                    icon: const Icon(LucideIcons.panelLeft),
                    onPressed: () => unawaited(_openContents(coordinator)),
                  ),
                // A phone's masthead holds two actions at most.
                if (!phone || !docsActions) const ThemeModeButton(),
              ],
            ),
      body: Row(
        crossAxisAlignment: .stretch,
        children: [
          if (phone || maximized)
            const SizedBox.shrink()
          else
            AppNavRail(
              destinations: _destinations,
              selectedIndex: selected,
              onDestinationSelected: open,
            ),
          Expanded(key: _sectionKey, child: body),
        ],
      ),
      bottomNavigationBar: phone && !maximized
          ? AppBottomBar(
              destinations: _destinations,
              selectedIndex: selected,
              onDestinationSelected: open,
            )
          : null,
    );
  }

  /// The contents of the page on screen, as a sheet pushed over it — or the
  /// list of pages, where no page is on screen. Nothing more when the sheet
  /// is open already.
  static Future<void> _openContents(AppCoordinator coordinator) async {
    switch (coordinator.module.docsPath.activeRoute) {
      case DocsContentsSheetRoute():
        return;
      case DocsPageRoute(:final slug):
        await coordinator.push(DocsContentsSheetRoute(slug: slug));
      case _:
        await coordinator.navigate(DocsIndexRoute());
    }
  }

  /// The docs' search. Over the contents sheet it takes the sheet's place
  /// (`pushReplacement`): the sheet was about the page being left, so back
  /// returns to that page, not to the sheet.
  static Future<void> _search(AppCoordinator coordinator) =>
      coordinator.module.docsPath.activeRoute is RouteSheet
      ? coordinator.pushReplacement(DocsSearchRoute())
      : coordinator.navigate(DocsSearchRoute());
}
