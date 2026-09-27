import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:docs_example/demo/demo_masthead_actions.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/docs_routes.dart';
import 'package:docs_example/app/router/shell.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';

/// `AppShell` around the section on screen: Home, Docs, App and Logs as its
/// destinations, the logo on the masthead.
///
/// Which destination is selected is the router's — the shell's branch that
/// is active — so the browser's back button moves the selection too. The
/// landing page, the docs and the log lay out their own columns and get the
/// whole width. The masthead is the one app bar of every screen: the docs
/// bring their contents and search there where the window has no room for
/// their sidebar, the demo its sync status and its user.
class SiteShellView extends StatelessWidget {
  const SiteShellView({
    super.key,
    required this.coordinator,
    required this.body,
  });

  final AppCoordinator coordinator;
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([coordinator.sections, coordinator.docsPath]),
    builder: (context, _) {
      final section = coordinator.section;
      final phone = AppWindowSize.of(context) == AppWindowSize.compact;
      final docsActions =
          section == AppSection.docs &&
          !AppDocsColumns.of(context).showsSidebar;
      return AppShell(
        destinations: _destinations,
        selectedIndex: coordinator.sections.activeIndex,
        onDestinationSelected: (index) =>
            unawaited(coordinator.openSection(AppSection.values[index])),
        title: const AppLogo(),
        maxContentWidth: section == AppSection.demo
            ? AppTokens.contentMaxWidth
            : double.infinity,
        actions: [
          if (section == AppSection.demo) const DemoMastheadActions(),
          if (docsActions) ...[
            IconButton(
              tooltip: 'Contents',
              icon: const Icon(LucideIcons.panelLeft),
              onPressed: () => unawaited(_openContents()),
            ),
            IconButton(
              tooltip: 'Search the docs',
              icon: const Icon(LucideIcons.search),
              onPressed: () =>
                  unawaited(coordinator.navigate(DocsSearchRoute())),
            ),
          ],
          // A phone's masthead holds two actions at most.
          if (!phone ||
              section == AppSection.home ||
              section == AppSection.logs)
            const ThemeModeButton(),
        ],
        body: body,
      );
    },
  );

  /// The contents of the page on screen, as a sheet over it — or the list
  /// of pages, where no page is on screen.
  Future<void> _openContents() =>
      coordinator.navigate(switch (coordinator.docsPath.activeRoute) {
        DocsPageRoute(:final slug) ||
        DocsContentsRoute(:final slug) => DocsContentsRoute(slug: slug),
        _ => DocsIndexRoute(),
      });
}

/// Follows the system, or stays light, or dark: one tap moves to the next.
class ThemeModeButton extends StatelessWidget {
  const ThemeModeButton({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<ThemeModeCubit, ThemeMode>(
        builder: (context, mode) => IconButton(
          tooltip: switch (mode) {
            ThemeMode.system => 'Theme: follows the system — tap for light',
            ThemeMode.light => 'Theme: light — tap for dark',
            ThemeMode.dark => 'Theme: dark — tap to follow the system',
          },
          icon: Icon(switch (mode) {
            ThemeMode.system => LucideIcons.sunMoon,
            ThemeMode.light => LucideIcons.sun,
            ThemeMode.dark => LucideIcons.moon,
          }),
          onPressed: () => context.read<ThemeModeCubit>().cycle(),
        ),
      );
}
