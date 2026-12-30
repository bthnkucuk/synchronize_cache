import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/branch_stack.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/close_overlays_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/shell/widgets/theme_mode_button.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// The frame around every section — ire's `MainTabLayout`: the layout of
/// the site's branched path, which [SiteShellView] draws around the section
/// on screen.
///
/// The sections are built as zenrouter builds a branched path — every one
/// kept alive, one shown — with the tickers of the hidden ones muted
/// ([BranchStack]): the landing page's animations do not run while the
/// reader is in the docs.
///
/// It is the one layout on the root stack, where the search palette lies
/// over it. Its own rule, [CloseOverlaysRule], closes the palette whenever
/// a navigation brings the shell back to the top.
final class SiteShellLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  List<RedirectRule> get redirectRules => [
    ...super.redirectRules,
    const CloseOverlaysRule(),
  ];

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.sections;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SiteShellView(
        body: BranchStack(
          path: coordinator.module.sections,
          coordinator: coordinator,
        ),
      );
}

/// The site's frame, built by its layout route — ire's `MainTabView`: the
/// masthead with the logo, the sections (Home, Docs, App, Logs) on a rail or
/// a bottom bar, and [body], the section on screen.
///
/// Which section is selected is the router's — the branch that is active,
/// none while it shows a URL nobody knew ([SiteNavigation.selectedSection])
/// — so the browser's back button moves the selection too; a tap opens the
/// section ([SiteNavigation.openSection]). Every section lays out its own columns
/// and gets the whole width: the landing page, the docs, the log — and the
/// demo, which is a window of its own that stops at its own width. The
/// masthead is the one app bar of every screen: its search slot always holds
/// the site's search — a field-looking button with its ⌘K on a tablet or a
/// desktop, the search icon on a phone — which opens the search palette over
/// the page; the docs bring their contents there too where the window has no
/// room for their sidebar. Nothing of the demo is in it: the demo's device,
/// user and sync status are in its window's title bar.
///
/// While the demo's window is maximized and on screen, the masthead and the
/// site's navigation step aside and the window fills the viewport. On a
/// phone the site's bottom bar steps aside whenever the window is on
/// screen: the window has a bottom bar of its own, the demo's sections, and
/// its title bar's close goes back to the site — two bars, one on the
/// other, took a phone's height for nothing (QA 2026-09-28).
final class SiteShellView extends StatelessWidget {
  const new({super.key, required this.body});

  /// The branched path of the sections: their navigators, one on screen.
  final Widget body;

  /// The sections — "App" with the demo's devices as its menu: a
  /// right-click or a long-press on it (or the menu key) lists the windows
  /// on the page, opens another device's, closes one; next to the rail's
  /// item on a tablet or a desktop, as a sheet route on a phone. A tap
  /// still opens the demo.
  static List<AppDestination> _destinations(AppCoordinator coordinator) => [
    const AppDestination(
      label: 'Home',
      icon: Icon(LucideIcons.house),
      selectedIcon: Icon(LucideIcons.house),
    ),
    const AppDestination(
      label: 'Docs',
      icon: Icon(LucideIcons.bookOpen),
      selectedIcon: Icon(LucideIcons.bookOpenText),
    ),
    AppDestination(
      label: 'App',
      icon: const Icon(LucideIcons.listChecks),
      selectedIcon: const Icon(LucideIcons.listChecks),
      menu: AppDestinationMenu(
        label: 'Devices',
        entries: () => DemoWindowsView.devicesMenu(coordinator),
        onSheet: () => unawaited(DemoWindowsView.openDevicesSheet(coordinator)),
      ),
    ),
    const AppDestination(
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
    // The demo's window the reader is in decides: whether it is on screen,
    // whether it is maximized.
    return ListenableBuilder(
      listenable: module.windows,
      builder: (context, _) =>
          BlocSignalBuilder<DemoWindowCubit, DemoWindowState>(
            bloc: module.windows.focused.chrome,
            builder: (context, window) => ListenableBuilder(
              listenable: Listenable.merge([
                module.sections,
                module.homePath,
                module.docsPath,
                module.windows.focused.stack,
              ]),
              // Back with nothing left to pop in the section — Android's
              // key or gesture — is the site's way back
              // (SiteNavigation.back): a pop blocked here is what tells the
              // engine that the app takes back, which Android 16 asks
              // before it hands one over. At Home the system's: the app
              // goes away.
              builder: (context, _) => PopScope<Object?>(
                canPop: !DI.site.takesBack,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) unawaited(DI.site.back());
                },
                child: _frame(context, coordinator, window),
              ),
            ),
          ),
    );
  }

  Widget _frame(
    BuildContext context,
    AppCoordinator coordinator,
    DemoWindowState window,
  ) {
    final module = coordinator.module;
    final site = DI.site;
    final section = site.section;
    final size = AppWindowSize.of(context);
    final phone = size == AppWindowSize.compact;
    final selected = site.selectedSection?.index ?? -1;
    void open(int index) =>
        unawaited(site.openSection(AppSection.values[index]));

    // The demo's window fills the viewport while it is maximized and on
    // screen — not over the sign-in, which is a page of the site.
    final windowOnScreen =
        section == AppSection.demo &&
        module.windows.focused.stack.stack.any(
          (route) => route is DemoTabsLayout,
        );
    final maximized = window.maximized && windowOnScreen;
    final docsActions =
        section == AppSection.docs && !AppDocsColumns.of(context).showsSidebar;
    return Scaffold(
      appBar: maximized
          ? null
          : AppMasthead(
              title: const AppLogo(),
              search: AppSearchTrigger(
                compact: phone,
                width: size == AppWindowSize.expanded ? 280 : 200,
                shortcut: AppKeyHint.command('K'),
                onPressed: () => unawaited(
                  coordinator.pushOrMoveToTop(SearchRoute.reopen()),
                ),
              ),
              actions: [
                if (docsActions)
                  AppIconButton(
                    tooltip: 'Contents',
                    icon: const Icon(LucideIcons.panelLeft),
                    onPressed: () => unawaited(_openContents(coordinator)),
                  ),
                // A phone's masthead holds the search and two actions at most.
                if (!phone ||
                    section == AppSection.home ||
                    section == AppSection.logs)
                  const ThemeModeButton(),
              ],
            ),
      body: Row(
        crossAxisAlignment: .stretch,
        children: [
          if (phone || maximized)
            const SizedBox.shrink()
          else
            AppNavRail(
              destinations: _destinations(coordinator),
              selectedIndex: selected,
              onDestinationSelected: open,
            ),
          // A semantics container of its own: every page of a section's
          // navigator lies over a modal barrier, which drops whatever was
          // painted before it in the same container — the rail, for a screen
          // reader, was not there at all. The frame's region between the
          // rail and a phone's bottom bar, for the keyboard.
          Expanded(
            key: _sectionKey,
            child: Semantics(
              container: true,
              child: AppFocusRegion(
                region: AppFrameRegion.section,
                child: body,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: phone && !windowOnScreen
          ? AppBottomBar(
              destinations: _destinations(coordinator),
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
}
