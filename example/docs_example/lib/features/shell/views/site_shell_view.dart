import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/branch_stack.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/close_overlays_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/widgets/demo_masthead_actions.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/widgets/theme_mode_button.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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
/// Which section is selected is the router's — the branch that is active —
/// so the browser's back button moves the selection too; a tap opens the
/// section through the coordinator. The landing page, the docs and the log
/// lay out their own columns and get the whole width; the demo's column
/// stops at the content width on a desktop. The masthead is the one app bar
/// of every screen: its search slot always holds the site's search — a
/// field-looking button with its ⌘K on a tablet or a desktop, the search
/// icon on a phone — which opens the search palette over the page; the
/// docs bring their contents there too where the window has no room for
/// their sidebar, the demo its sync status and its user.
///
/// One tree at every width: the frame's chrome — the rail or the bottom
/// bar, the cap on the demo's width — changes around [body], which keeps
/// its place and its key. A resize, a phone turned sideways, keeps the
/// sections' navigators, the routes pushed on them and what was typed.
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
    return ListenableBuilder(
      listenable: Listenable.merge([module.sections, module.docsPath]),
      builder: (context, _) {
        final section = coordinator.section;
        final size = AppWindowSize.of(context);
        final phone = size == AppWindowSize.compact;
        final selected = module.sections.activeIndex;
        void open(int index) =>
            unawaited(coordinator.openSection(AppSection.values[index]));

        final docsActions =
            section == AppSection.docs &&
            !AppDocsColumns.of(context).showsSidebar;
        return Scaffold(
          appBar: AppMasthead(
            title: const AppLogo(),
            search: AppSearchTrigger(
              compact: phone,
              width: size == AppWindowSize.expanded ? 280 : 200,
              shortcut: AppKeyHint.command('K'),
              onPressed: () =>
                  unawaited(coordinator.pushOrMoveToTop(SearchRoute.reopen())),
            ),
            actions: [
              if (section == AppSection.demo) const DemoMastheadActions(),
              if (docsActions)
                IconButton(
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
              if (phone)
                const SizedBox.shrink()
              else
                AppNavRail(
                  destinations: _destinations,
                  selectedIndex: selected,
                  onDestinationSelected: open,
                ),
              Expanded(
                key: _sectionKey,
                child: Align(
                  alignment: .topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth:
                          size == AppWindowSize.expanded &&
                              section == AppSection.demo
                          ? AppTokens.contentMaxWidth
                          : double.infinity,
                    ),
                    child: body,
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: phone
              ? AppBottomBar(
                  destinations: _destinations,
                  selectedIndex: selected,
                  onDestinationSelected: open,
                )
              : null,
        );
      },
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
