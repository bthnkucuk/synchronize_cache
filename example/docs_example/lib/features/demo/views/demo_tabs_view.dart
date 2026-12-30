import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/lost_focus_keys.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_conflict_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_counts_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_messages.dart';
import 'package:docs_example/features/demo/cubit/demo_strip_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/close_device_dialog_view.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/demo/views/look_inside_sheet_view.dart';
import 'package:docs_example/features/demo/views/new_sheet_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/widgets/sync_status_pill.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

// The window's layout route is in the main bundle — the route module binds
// its path to it — and builds [DemoTabsView] once the demo's part is there.
export 'package:docs_example/features/demo/views/demo_layout.dart'
    show DemoTabsLayout;

/// A tab of the demo's window — ire's `<Feature>Tab`: its layout is the
/// window's, and it belongs to a [section], which the window's navigation
/// selects while it is on screen.
///
/// Every tab is a URL, and the active tab's URL is the address bar's.
/// Opened from its URL — a link, the browser's back or forward, a refresh —
/// a tab closes what lies over the window first (a sheet, a dialog: they
/// belong to the tab that was on screen), then zenrouter navigates to it:
/// the tabs' path activates it, or opens it when it is not open yet, and
/// never closes another tab ([DeeplinkStrategy.custom]).
mixin DemoTab on AppRoute implements RouteDeepLink {
  /// The section the tab belongs to.
  DemoSection get section;

  /// The tab's id in the strip: its URL's path, which neither a query (a
  /// search tab's) nor the sticky `?device=` changes.
  String get tabId => toUri().path;

  @override
  Type? get layout => DemoTabsLayout;

  @override
  DeeplinkStrategy get deeplinkStrategy => .custom;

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

/// An item opened in a tab of its own — a todo, a note, a page of the lab —
/// after the pinned sections: closable, and named after its item.
mixin DemoItemTab on DemoTab {
  /// The tab's icon.
  IconData get tabIcon;

  /// What the tab is called until [watchLabel] says better.
  String get tabLabel;

  /// The tab's title as it changes — a todo's title — read from [session];
  /// `null` while there is none. A tab named once and for all needs none.
  Stream<String?> watchLabel(Session session) => const Stream.empty();

  /// The URL of the question the tab asks before it closes with unsaved
  /// edits ([CloseTabDialogRoute]) — `null` for a tab that never holds any.
  Uri? get closeLocation => null;
}

/// Opening, activating and closing the demo's tabs — what the tab strip,
/// the navigation, the lists and the close chord do.
///
/// A tab opens through the router, in the window it drives — the one the
/// reader is in: a tap on a window makes it that one before the tap does
/// anything. What only reads or closes the tabs of a window says which
/// ([window]; the router's by default).
abstract final class DemoTabs {
  /// Opens [tab], or activates it when it is open: what a click on a row or
  /// a tab does. As its URL would ([SiteNavigation.openLink]) — whatever
  /// lies over the window closes — with a history entry of its own, so the
  /// browser's back returns to the tab that was on screen.
  static Future<void> open(DemoTab tab) => DI.site.openLink(tab);

  static DemoWindow _in(DemoWindow? window) =>
      window ?? DI.coordinator.module.windows.target;

  /// Closes the item tab [tab] of [window]. A tab with unsaved edits asks
  /// first, with a dialog route ([CloseTabDialogRoute]); a pinned tab
  /// stays.
  ///
  /// Closing is not a step of the history: the tab that becomes active
  /// takes the closed one's history entry.
  static Future<void> close(DemoTab tab, {DemoWindow? window}) async {
    final coordinator = DI.coordinator;
    final into = _in(window);
    final tabs = into.tabs;
    if (!tabs.stack.contains(tab) || tabs.isPinned(tab)) return;
    if (tab case final DemoItemTab item
        when item.closeLocation != null && into.drafts.isDirty(tab.tabId)) {
      await coordinator.push<bool>(CloseTabDialogRoute(tab: item));
      return;
    }
    await closeNow(tab, window: into);
  }

  /// Closes [tab] of [window] without asking.
  static Future<void> closeNow(DemoTab tab, {DemoWindow? window}) {
    final into = _in(window);
    return DI.coordinator.runNavigationTransaction(
      () => into.tabs.close(tab),
      historyIntent: .replace,
    );
  }

  /// Closes the active tab of [window] — the close chord. Nothing while
  /// something lies over the window or the active tab is pinned.
  static Future<void> closeActive({DemoWindow? window}) async {
    final into = _in(window);
    if (into.stack.activeRoute is! DemoTabsLayout) return;
    final active = into.tabs.activeRoute;
    if (active is DemoTab && !into.tabs.isPinned(active)) {
      await close(active, window: into);
    }
  }

  /// The open tab of [window] whose strip id is [id].
  static DemoTab? byId(String id, {DemoWindow? window}) {
    for (final tab in _in(window).tabs.stack) {
      if (tab case final DemoTab tab when tab.tabId == id) return tab;
    }
    return null;
  }

  /// The section of the tab [window] shows: the one its navigation
  /// selects.
  static DemoSection sectionOf(DemoWindow window) {
    final tabs = window.tabs;
    if (tabs.stack.isEmpty) return DemoSection.todos;
    return switch (tabs.activeRoute) {
      final DemoTab tab => tab.section,
      _ => DemoSection.todos,
    };
  }

  /// The pinned tab of [section] in [window].
  static DemoTab pinnedOf(DemoSection section, {DemoWindow? window}) =>
      _in(window).tabs.pinned
          .cast<DemoTab>()
          .firstWhere((tab) => tab.section == section);

  /// Leaves the demo for the page of the site the reader came from — the
  /// close button of the one window on the page. The window comes back as
  /// it was: its tabs stay open, and it is back in the page.
  static Future<void> closeWindow({DemoWindow? window}) async {
    final site = DI.site;
    _in(window).chrome.setMaximized(false);
    await site.openSection(site.beforeDemo);
  }

  /// The close button of [window]: with other windows on the page it
  /// closes this one — its device's session ends, the reader goes to the
  /// window next to it; the only window goes back to the site instead
  /// ([closeWindow]).
  static Future<void> closeDevice(DemoWindow window) async {
    final windows = DI.coordinator.module.windows;
    if (windows.all.length < 2) return closeWindow(window: window);
    // Unsaved edits of its tabs would go with it: it asks first.
    if (window.drafts.value.isNotEmpty) {
      await DI.coordinator.push<bool>(
        CloseDeviceDialogRoute(deviceId: window.id),
      );
      return;
    }
    await windows.close(window);
  }
}

/// The chord that closes the active tab, as the strip's × tooltip names it.
///
/// A browser keeps ⌘W and Ctrl+W (and Ctrl+T, Ctrl+Tab) for its own tabs
/// and never hands them to a page, so the web build binds Alt+W — ⌥W on a
/// Mac — and says so. A native build binds ⌘W or Ctrl+W as well, and names
/// that one.
String closeTabHint(TargetPlatform platform) {
  final apple =
      platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
  if (kIsWeb) return apple ? '⌥W' : 'Alt+W';
  return apple ? '⌘W' : 'Ctrl+W';
}

/// The chords [DemoTabsView] binds to close the active tab of [window].
Map<ShortcutActivator, VoidCallback> _closeTabShortcuts(
  TargetPlatform platform,
  DemoWindow window,
) {
  final apple =
      platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
  void close() {
    // A text field keeps its keys: ⌥W types a character on a Mac.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return;
    }
    unawaited(DemoTabs.closeActive(window: window));
  }

  return {
    const SingleActivator(LogicalKeyboardKey.keyW, alt: true): close,
    if (!kIsWeb)
      SingleActivator(LogicalKeyboardKey.keyW, meta: apple, control: !apple):
          close,
  };
}

/// The demo as an app of its own: one [AppWindow] per device — [window] —
/// around everything the demo shows there while somebody is signed in.
///
/// - The title bar: the app's name, the device (leading), the signed-in
///   user — a pill that opens the users' menu — and the sync status
///   (trailing); "New device" opens the next device's window beside this
///   one, maximize fills the viewport (the window's own chrome), close goes
///   back to the site — or, with other windows on the page, closes this
///   one.
/// - The tab strip: the sections pinned, then the opened items, closable,
///   marked while they hold unsaved edits; the close chord in the ×'s
///   tooltip ([closeTabHint]); at its end the "+", a menu of what can be
///   made ([NewSheetRoute.newMenu]).
/// - The navigation: the sections with the counts waiting on them — a
///   sidebar on a tablet or a desktop, a bottom bar on a phone.
/// - The body: the tabs ([tabs], a [TabsPathView]), built again from
///   nothing for another user — nothing of the last one's stays.
///
/// Its toasts appear over its body. The sheets and dialogs of the window
/// lie over it, on its stack.
final class DemoTabsView extends StatelessWidget {
  const new({super.key, required this.window, required this.tabs});

  /// The window: its device, its session, its tabs and its chrome.
  final DemoWindow window;

  /// The tabs' content, from the layout's `buildPath`.
  final Widget tabs;

  /// The app's name, in the title bar.
  static const title = 'Todo Advanced';

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SessionCubit, SessionState>(
        bloc: window.session,
        buildWhen: (previous, current) =>
            !identical(previous.session, current.session) ||
            previous.opening != current.opening,
        builder: (context, state) =>
            BlocSignalBuilder<DemoWindowCubit, DemoWindowState>(
              bloc: window.chrome,
              builder: (context, chrome) {
                final session = state.session;
                if (session == null) {
                  final opening = state.opening;
                  // Opening a user's data is a transient state: data that
                  // opens within the design's delay is simply there.
                  return DemoWindowFrame(
                    window: window,
                    chrome: chrome,
                    body: AppPending(
                      pending: opening != null,
                      placeholder: AppEmptyState(
                        icon: LucideIcons.hourglass,
                        title: "Opening $opening's data…",
                      ),
                      builder: (_) => const AppEmptyState(
                        icon: LucideIcons.hourglass,
                        title: 'Nobody is signed in',
                      ),
                    ),
                  );
                }
                return MultiBlocSignalProvider(
                  key: ObjectKey(session),
                  providers: [
                    BlocSignalProvider<DemoStripCubit>(
                      create: (_) => DemoStripCubit(
                        path: window.tabs,
                        session: session,
                        drafts: window.drafts,
                      ),
                    ),
                    BlocSignalProvider<DemoCountsCubit>(
                      create: (_) => DemoCountsCubit(session),
                    ),
                    BlocSignalProvider<DemoToastsCubit>(
                      create: (_) => DemoToastsCubit(
                        sync: session.sync.service,
                        messages: window.messages,
                        demoPath: window.stack,
                        windowOnTop: () =>
                            window.stack.activeRoute is DemoTabsLayout,
                      ),
                    ),
                    BlocSignalProvider<DemoConflictCubit>(
                      create: (_) => DemoConflictCubit(
                        window,
                        session.sync.conflicts,
                        DI.coordinator,
                      ),
                    ),
                  ],
                  child: DemoWindowFrame(
                    window: window,
                    chrome: chrome,
                    session: session,
                    body: KeyedSubtree(
                      key: ObjectKey(session),
                      child: _Listeners(child: tabs),
                    ),
                  ),
                );
              },
            ),
      );
}

/// A device's [AppWindow] around [body], with the navigation and the tabs
/// of [session] when somebody is signed in — and without them, around the
/// device's sign-in.
///
/// Its title bar says the device, and its buttons are the window's: "New
/// device" (the next device's window beside this one, while the page has
/// room for it), maximize, and close — back to the site when it is the only
/// window on the page, else this window closed.
class DemoWindowFrame extends StatelessWidget {
  const new({
    super.key,
    required this.window,
    required this.chrome,
    required this.body,
    this.session,
  });

  final DemoWindow window;
  final DemoWindowState chrome;
  final Widget body;
  final Session? session;

  @override
  Widget build(BuildContext context) {
    final session = this.session;
    final platform = Theme.of(context).platform;
    final windows = DI.coordinator.module.windows;
    final closeTab = _closeTabShortcuts(platform, window);
    return LostFocusKeys(
      // The close chord while the focus is nowhere — the page lost the
      // browser's focus: the window the reader is in, while the demo is
      // on screen, closes its tab.
      bindings: closeTab,
      enabled: () =>
          window.isOpen &&
          identical(DI.windows.focused, window) &&
          DI.site.section == AppSection.demo,
      child: CallbackShortcuts(
        bindings: closeTab,
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: windows,
            builder: (context, _) {
              final alone = windows.all.length < 2;
              return AppWindow(
                title: DemoTabsView.title,
                logo: const AppLogo.mark(size: AppTokens.iconLg),
                leading: [
                  AppStamp(window.device.label, icon: LucideIcons.smartphone),
                ],
                trailing: [
                  if (session != null) ...[
                    UserPill(userId: session.userId),
                    SyncStatusPill(session: session),
                  ],
                ],
                maximized: chrome.maximized,
                // Maximizing a window puts the reader in it: the row fills
                // with the window the reader is in. A pointer's press did
                // that before the button's tap; a click through the
                // accessibility tree taps the button alone, and the window
                // stayed in the row, maximized in name only (QA round 3's
                // N24).
                onMaximizedChanged: (maximized) {
                  // Everything moves: a tooltip that shows is about a place
                  // that is gone (QA round 3's N25).
                  AppTooltip.dismissAll();
                  window.chrome.setMaximized(maximized);
                  if (maximized) unawaited(windows.focus(window));
                },
                onClose: () => unawaited(DemoTabs.closeDevice(window)),
                closeTooltip: alone
                    ? 'Back to the site'
                    : 'Close ${window.device.label}',
                onNew: windows.full
                    ? null
                    : () => unawaited(DemoWindowsView.openNext(DI.coordinator)),
                newTooltip: DemoWindowsView.newTooltip(windows),
                tabStrip: session == null
                    ? null
                    : BlocSignalBuilder<DemoStripCubit, DemoStripState>(
                        builder: (context, strip) => AppTabStrip(
                          tabs: strip.tabs,
                          activeId: strip.activeId,
                          onSelect: (id) {
                            final tab = DemoTabs.byId(id, window: window);
                            if (tab != null) unawaited(DemoTabs.open(tab));
                          },
                          onClose: (id) {
                            final tab = DemoTabs.byId(id, window: window);
                            if (tab != null) {
                              unawaited(DemoTabs.close(tab, window: window));
                            }
                          },
                          shortcutHint: closeTabHint(platform),
                          semanticLabel: 'Open tabs of the demo',
                          actions: [_NewMenu(window: window)],
                        ),
                      ),
                sidebar: session == null
                    ? null
                    : _Navigation(
                        window: window,
                        chrome: chrome,
                        sidebar: true,
                      ),
                bottomBar: session == null
                    ? null
                    : _Navigation(
                        window: window,
                        chrome: chrome,
                        sidebar: false,
                      ),
                body: body,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The tab strip's "+": what can be made — a todo, a note, another
/// device's window — in the design's adaptive menu ([AppMenu]): next to the
/// "+" on a tablet or a desktop, the sheet `/app/new` on a phone
/// ([NewSheetRoute]). A tap opens it — never a todo by itself, whichever
/// section is on screen; the section's own kind comes first, so Enter,
/// Enter makes one.
class _NewMenu extends StatelessWidget {
  const new({required this.window});

  final DemoWindow window;

  @override
  Widget build(BuildContext context) => AppMenu(
    semanticLabel: 'New',
    entries: () => NewSheetRoute.newMenu(DI.coordinator, window),
    onSheet: () => unawaited(NewSheetRoute.open(DI.coordinator)),
    builder: (context, toggle) => AppIconButton(
      tooltip: 'New…',
      onPressed: toggle,
      icon: const Icon(LucideIcons.plus),
    ),
  );
}

/// What the window does by itself, inside its body: shows its toasts — the
/// window's own, over its body ([DemoToastsCubit]) — and asks about a
/// conflict as soon as it may ([DemoConflictCubit]).
class _Listeners extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocSignalListener<DemoToastsCubit, DemoToasts?>(
        listener: (context, toasts) {
          for (final Message message in toasts?.messages ?? const []) {
            message.showToast(context);
          }
        },
        child: BlocSignalListener<DemoConflictCubit, ConflictInfo?>(
          listener: (context, conflict) {
            if (conflict == null) return;
            unawaited(context.read<DemoConflictCubit>().openQuestion(conflict));
          },
          child: child,
        ),
      );
}

/// The sections, with their counts: the sidebar, or the phone's bottom bar.
class _Navigation extends StatelessWidget {
  const new({
    required this.window,
    required this.chrome,
    required this.sidebar,
  });

  final DemoWindow window;
  final DemoWindowState chrome;
  final bool sidebar;

  void _select(String id) {
    // A phone's entry for a whole group: its sheet lists the sections.
    if (DemoSectionGroup.byId(id) == DemoSectionGroup.inside) {
      unawaited(LookInsideSheetRoute.open(DI.coordinator));
      return;
    }
    final section = DemoSection.byId(id);
    if (section == null) return;
    unawaited(DemoTabs.open(DemoTabs.pinnedOf(section, window: window)));
  }

  static AppSidebarItem _item(DemoSection section, DemoCounts counts) =>
      AppSidebarItem(
        id: section.id,
        label: section.label,
        icon: section.icon,
        selectedIcon: section.selectedIcon,
        badges: [
          AppSidebarBadge.pending(counts.pendingOf(section)),
          AppSidebarBadge.conflicts(counts.conflictsOf(section)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final selected = context.select<DemoStripCubit, DemoSection>(
      (strip) => strip.value.section,
    );
    final counts = context.value<DemoCountsCubit, DemoCounts>();
    final sections = [
      for (final group in DemoSectionGroup.values)
        AppSidebarSection(
          title: group.title,
          items: [for (final section in group.sections) _item(section, counts)],
          // On a phone, "Look inside" is one entry: five at most.
          barEntry: switch (group.icon) {
            final icon? => AppSidebarItem(
              id: group.id,
              label: group.title,
              icon: icon,
            ),
            null => null,
          },
        ),
    ];
    if (!sidebar) {
      return AppWindowBottomBar.ofSections(
        sections: sections,
        selectedId: selected.id,
        onSelected: _select,
      );
    }
    return AppSidebar(
      sections: sections,
      selectedId: selected.id,
      onSelected: _select,
      collapsed: chrome.sidebarCollapsed,
      onCollapsedChanged: window.chrome.setSidebarCollapsed,
    );
  }
}
