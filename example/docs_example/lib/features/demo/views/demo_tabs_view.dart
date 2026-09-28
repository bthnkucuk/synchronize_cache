import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_conflict_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_counts_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_messages.dart';
import 'package:docs_example/features/demo/cubit/demo_strip_cubit.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/widgets/sync_status_pill.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo's window — the layout route of its tabs: the page of the demo's
/// stack that draws the app in a window ([DemoTabsView]), with the tabs'
/// path ([TabsPath]) as its content.
///
/// It is the bottom of the demo's stack while somebody is signed in; the
/// sheets and dialogs of the demo are pushed on the same stack, over it.
final class DemoTabsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => DemoLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.demoTabs;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DemoTabsView(tabs: buildPath(coordinator));
}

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
abstract final class DemoTabs {
  /// Opens [tab], or activates it when it is open: what a click on a row or
  /// a tab does. As its URL would ([AppCoordinator.openLink]) — whatever
  /// lies over the window closes — with a history entry of its own, so the
  /// browser's back returns to the tab that was on screen.
  static Future<void> open(DemoTab tab) => DI.coordinator.openLink(tab);

  /// Closes the item tab [tab]. A tab with unsaved edits asks first, with
  /// a dialog route ([CloseTabDialogRoute]); a pinned tab stays.
  ///
  /// Closing is not a step of the history: the tab that becomes active
  /// takes the closed one's history entry.
  static Future<void> close(DemoTab tab) async {
    final coordinator = DI.coordinator;
    final tabs = coordinator.module.demoTabs;
    if (!tabs.stack.contains(tab) || tabs.isPinned(tab)) return;
    if (tab case final DemoItemTab item
        when item.closeLocation != null && DI.drafts.isDirty(tab.tabId)) {
      await coordinator.push<bool>(CloseTabDialogRoute(tab: item));
      return;
    }
    await closeNow(tab);
  }

  /// Closes [tab] without asking.
  static Future<void> closeNow(DemoTab tab) =>
      DI.coordinator.runNavigationTransaction(
        () => DI.coordinator.module.demoTabs.close(tab),
        historyIntent: .replace,
      );

  /// Closes the active tab — the close chord. Nothing while something lies
  /// over the window or the active tab is pinned.
  static Future<void> closeActive() async {
    final module = DI.coordinator.module;
    if (module.demoPath.activeRoute is! DemoTabsLayout) return;
    final active = module.demoTabs.activeRoute;
    if (active is DemoTab && !module.demoTabs.isPinned(active)) {
      await close(active);
    }
  }

  /// The open tab whose strip id is [id].
  static DemoTab? byId(String id) {
    for (final tab in DI.coordinator.module.demoTabs.stack) {
      if (tab case final DemoTab tab when tab.tabId == id) return tab;
    }
    return null;
  }

  /// The pinned tab of [section].
  static DemoTab pinnedOf(DemoSection section) => DI
      .coordinator
      .module
      .demoTabs
      .pinned
      .cast<DemoTab>()
      .firstWhere((tab) => tab.section == section);

  /// Leaves the demo for the page of the site the reader came from — the
  /// window's close button. The window comes back as it was: its tabs stay
  /// open, and it is back in the page.
  static Future<void> closeWindow() async {
    final coordinator = DI.coordinator;
    DI.demoWindow.setMaximized(false);
    await coordinator.openSection(coordinator.sectionBeforeDemo);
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

/// The chords [DemoTabsView] binds to close the active tab.
Map<ShortcutActivator, VoidCallback> _closeTabShortcuts(
  TargetPlatform platform,
) {
  final apple =
      platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
  void close() {
    // A text field keeps its keys: ⌥W types a character on a Mac.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return;
    }
    unawaited(DemoTabs.closeActive());
  }

  return {
    const SingleActivator(LogicalKeyboardKey.keyW, alt: true): close,
    if (!kIsWeb)
      SingleActivator(LogicalKeyboardKey.keyW, meta: apple, control: !apple):
          close,
  };
}

/// The demo as an app of its own: one [AppWindow] around everything the
/// demo shows while somebody is signed in.
///
/// - The title bar: the app's name, the device (leading), the signed-in
///   user — a pill that opens the user sheet — and the sync status
///   (trailing); maximize fills the viewport ([DemoWindowCubit]), close
///   goes back to the site.
/// - The tab strip: the sections pinned, then the opened items, closable,
///   marked while they hold unsaved edits; the close chord in the ×'s
///   tooltip ([closeTabHint]).
/// - The navigation: the sections with the counts waiting on them — a
///   sidebar on a tablet or a desktop, a bottom bar on a phone.
/// - The body: the tabs ([tabs], a [TabsPathView]), built again from
///   nothing for another user — nothing of the last one's stays.
///
/// Its toasts appear over its body. The sheets and dialogs of the demo lie
/// over it, on the demo's stack.
final class DemoTabsView extends StatelessWidget {
  const new({super.key, required this.tabs});

  /// The tabs' content, from the layout's `buildPath`.
  final Widget tabs;

  /// The app's name, in the title bar.
  static const title = 'Todo Advanced';

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SessionCubit, SessionState>(
        bloc: DI.session,
        buildWhen: (previous, current) =>
            !identical(previous.session, current.session) ||
            previous.opening != current.opening,
        builder: (context, state) =>
            BlocSignalBuilder<DemoWindowCubit, DemoWindowState>(
              bloc: DI.demoWindow,
              builder: (context, window) {
                final session = state.session;
                if (session == null) {
                  return _Window(
                    window: window,
                    body: AppEmptyState(
                      icon: LucideIcons.hourglass,
                      title: state.opening == null
                          ? 'Nobody is signed in'
                          : "Opening ${state.opening}'s data…",
                    ),
                  );
                }
                return MultiBlocSignalProvider(
                  key: ObjectKey(session),
                  providers: [
                    BlocSignalProvider<DemoStripCubit>(
                      create: (_) => DemoStripCubit(
                        path: DI.coordinator.module.demoTabs,
                        session: session,
                        drafts: DI.drafts,
                      ),
                    ),
                    BlocSignalProvider<DemoCountsCubit>(
                      create: (_) => DemoCountsCubit(session),
                    ),
                    BlocSignalProvider<DemoToastsCubit>(
                      create: (_) {
                        final demo = DI.coordinator.module.demoPath;
                        return DemoToastsCubit(
                          sync: session.sync.service,
                          demoPath: demo,
                          windowOnTop: () => demo.activeRoute is DemoTabsLayout,
                        );
                      },
                    ),
                    BlocSignalProvider<DemoConflictCubit>(
                      create: (_) => DemoConflictCubit(
                        session.sync.conflicts,
                        DI.coordinator,
                      ),
                    ),
                  ],
                  child: _Window(
                    window: window,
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

/// The window around [body], with the navigation and the tabs of
/// [session] when somebody is signed in.
class _Window extends StatelessWidget {
  const new({required this.window, required this.body, this.session});

  final DemoWindowState window;
  final Widget body;
  final Session? session;

  @override
  Widget build(BuildContext context) {
    final session = this.session;
    final platform = Theme.of(context).platform;
    return CallbackShortcuts(
      bindings: _closeTabShortcuts(platform),
      child: Focus(
        autofocus: true,
        child: AppWindow(
          title: DemoTabsView.title,
          logo: const AppLogo.mark(size: AppTokens.iconLg),
          leading: [AppStamp(DI.device.label, icon: LucideIcons.smartphone)],
          trailing: [
            if (session != null) ...[
              UserPill(userId: session.userId),
              SyncStatusPill(session: session),
            ],
          ],
          maximized: window.maximized,
          onMaximizedChanged: DI.demoWindow.setMaximized,
          onClose: () => unawaited(DemoTabs.closeWindow()),
          closeTooltip: 'Back to the site',
          tabStrip: session == null
              ? null
              : BlocSignalBuilder<DemoStripCubit, DemoStripState>(
                  builder: (context, strip) => AppTabStrip(
                    tabs: strip.tabs,
                    activeId: strip.activeId,
                    onSelect: (id) {
                      final tab = DemoTabs.byId(id);
                      if (tab != null) unawaited(DemoTabs.open(tab));
                    },
                    onClose: (id) {
                      final tab = DemoTabs.byId(id);
                      if (tab != null) unawaited(DemoTabs.close(tab));
                    },
                    shortcutHint: closeTabHint(platform),
                    semanticLabel: 'Open tabs of the demo',
                    actions: const [
                      IconButton(
                        tooltip: 'New todo',
                        onPressed: TodosView.newTodo,
                        icon: Icon(LucideIcons.plus),
                      ),
                    ],
                  ),
                ),
          sidebar: session == null
              ? null
              : _Navigation(window: window, sidebar: true),
          bottomBar: session == null
              ? null
              : _Navigation(window: window, sidebar: false),
          body: body,
        ),
      ),
    );
  }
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
            unawaited(
              DI.coordinator.push(
                TodoConflictDialogRoute(id: conflict.conflict.entityId),
              ),
            );
          },
          child: child,
        ),
      );
}

/// The sections, with their counts: the sidebar, or the phone's bottom bar.
class _Navigation extends StatelessWidget {
  const new({required this.window, required this.sidebar});

  final DemoWindowState window;
  final bool sidebar;

  static void _select(String id) {
    final section = DemoSection.byId(id);
    if (section != null) unawaited(DemoTabs.open(DemoTabs.pinnedOf(section)));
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
    if (!sidebar) {
      return AppWindowBottomBar(
        items: [
          for (final section in DemoSection.values) _item(section, counts),
        ],
        selectedId: selected.id,
        onSelected: _select,
      );
    }
    return AppSidebar(
      sections: [
        for (final group in DemoSectionGroup.values)
          AppSidebarSection(
            title: group.title,
            items: [
              for (final section in DemoSection.values)
                if (section.group == group) _item(section, counts),
            ],
          ),
      ],
      selectedId: selected.id,
      onSelected: _select,
      collapsed: window.sidebarCollapsed,
      onCollapsedChanged: DI.demoWindow.setSidebarCollapsed,
    );
  }
}
