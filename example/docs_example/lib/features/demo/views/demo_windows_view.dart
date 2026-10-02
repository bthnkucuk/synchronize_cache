import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/demo_host.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo section's page: every window of the demo on the page, side by
/// side — one device each — with the device switcher where they do not all
/// fit ([AppWindowRow]).
///
/// Each window is a navigator of its own — its stack: the sign-in, or the
/// window with the sheets and dialogs over it — under a [DeviceScope] that
/// tells its screens which device they are, with what keeps its screens
/// and its session in step beside it (the demo's follower, once the demo
/// has started). A tap or the keyboard in a window makes it the focused
/// one; "New device" on the switcher opens the next one ([openNext]).
final class DemoWindowsView extends StatelessWidget {
  const new({super.key, required this.coordinator});

  final AppCoordinator coordinator;

  /// Opens a window for the next free device, focused, at the demo's first
  /// tab — or its sign-in: what "New device" does, in a window's title bar
  /// or on the switcher.
  static Future<void> openNext(AppCoordinator coordinator) async {
    await coordinator.module.windows.openNext(DemoIndexRoute.new);
  }

  /// What "New device" says: the device it opens.
  static String newTooltip(DemoWindows windows) {
    final next = windows.nextDevice;
    return next == null ? 'New device' : 'New device — ${next.label}';
  }

  /// The menu of the site's "App" item — an anchored menu on a desktop,
  /// its sheet on a phone (`/app/devices`): the windows on the page (the
  /// one the reader is in checked; a pick takes them there), a device to
  /// open for each free id, and — with two windows or more — each one to
  /// close.
  static List<AppMenuEntry> devicesMenu(AppCoordinator coordinator) {
    final windows = coordinator.module.windows;
    final open = windows.all;
    return [
      const AppMenuHeading('Devices on this page'),
      for (final window in open)
        AppMenuItem(
          label: window.device.label,
          icon: LucideIcons.smartphone,
          selected: identical(window, windows.focused),
          onSelected: () => unawaited(goTo(coordinator, window)),
        ),
      if (windows.freeDevices case final free when free.isNotEmpty) ...[
        const AppMenuDivider(),
        for (final device in free)
          AppMenuItem(
            label: 'Open device ${device.id}',
            icon: LucideIcons.plus,
            onSelected: () =>
                unawaited(windows.openDevice(device, DemoIndexRoute.new)),
          ),
      ],
      if (open.length > 1) ...[
        const AppMenuDivider(),
        for (final window in open)
          AppMenuItem(
            label: 'Close device ${window.id}',
            icon: LucideIcons.x,
            destructive: true,
            onSelected: () => unawaited(closeDevice(coordinator, window)),
          ),
      ],
    ];
  }

  /// Closes [window] — the devices menu's "Close device B": with unsaved
  /// edits in its tabs, the question first (`/app/devices/B/close`, a
  /// dialog route of the demo's), which closes it when answered.
  static Future<void> closeDevice(
    AppCoordinator coordinator,
    DemoWindow window,
  ) async {
    final windows = coordinator.module.windows;
    if (window.drafts.value.isEmpty) {
      await windows.close(window);
      return;
    }
    final question = await coordinator.parseRouteFromUri(
      appLocation(DemoRouteId.deviceClose, pathParameters: {'id': window.id}),
    );
    if (question != null) await coordinator.push(question);
  }

  /// Takes the reader to [window]: into it — and, from another section of
  /// the site, to the demo, where the window is as it was left. In the
  /// demo, a pick of a window is a tap on it: no step of the history.
  static Future<void> goTo(AppCoordinator coordinator, DemoWindow window) {
    final windows = coordinator.module.windows;
    final site = DI.site;
    if (site.section == AppSection.demo) return windows.focus(window);
    return coordinator.runNavigationTransaction(() async {
      await windows.focus(window);
      await site.openSection(AppSection.demo);
    }, historyIntent: NavigationHistoryIntent.push);
  }

  /// The devices as a sheet — the "App" item's menu on a phone: its URL,
  /// opened as a link would (the demo beneath it).
  static Future<void> openDevicesSheet(AppCoordinator coordinator) =>
      coordinator.runNavigationTransaction(
        () => coordinator.recoverUri(appLocation(DemoRouteId.devices)),
        historyIntent: NavigationHistoryIntent.push,
      );

  @override
  Widget build(BuildContext context) {
    final module = coordinator.module;
    final windows = module.windows;
    final demo = module.demo;
    // The windows that are open decide what else is listened to: each
    // window's "needs you".
    return ListenableBuilder(
      listenable: windows,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([
          windows,
          demo,
          for (final window in windows.all) window.needsYou,
        ]),
        builder: (context, _) {
          final focused = windows.focused;
          return BlocSignalBuilder<DemoWindowCubit, DemoWindowState>(
            bloc: focused.chrome,
            builder: (context, chrome) => AppWindowRow(
              focusedId: focused.id,
              recentIds: [for (final window in windows.recent) window.id],
              maximizedId: chrome.maximized ? focused.id : null,
              onFocus: (id) {
                final window = windows.byId(id);
                if (window != null) unawaited(windows.focus(window));
              },
              onNew: windows.full || !demo.started
                  ? null
                  : () => unawaited(openNext(coordinator)),
              newTooltip: newTooltip(windows),
              items: [
                for (final window in windows.all)
                  AppWindowRowItem(
                    id: window.id,
                    label: window.device.label,
                    // A conflict waits there: asked when the reader comes
                    // in; meanwhile the switcher says so.
                    attention: window.needsYou.value ? 'Needs you' : null,
                    child: DeviceScope(
                      window: window,
                      child: _WindowNavigator(
                        window: window,
                        coordinator: coordinator,
                        demo: demo,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One window's navigator — its stack's pages, built as zenrouter builds a
/// navigation path's, with a restoration id of the window's own — and,
/// beside it, not around it, what keeps the window's screens and its
/// device's session in step, so the navigator stays where it is when the
/// demo starts.
///
/// The navigator's key is the router's for the window's stack, as zenrouter
/// gives the navigators it builds: a back (Android's key or gesture) asks
/// the deepest navigator first — a sheet over the window closes, a dialog
/// no back closes stays — before the site's frame takes the reader back to
/// the site.
class _WindowNavigator extends StatelessWidget {
  const new({
    required this.window,
    required this.coordinator,
    required this.demo,
  });

  final DemoWindow window;
  final AppCoordinator coordinator;
  final DemoHost demo;

  StackTransition<AppRoute> _page(AppRoute route) {
    if (route case RouteTransition()) {
      return (route as RouteTransition).transition<AppRoute>(coordinator);
    }
    final builder = Builder(
      builder: (context) => route.build(coordinator, context),
    );
    final restorationId = coordinator.resolveRouteId(route);
    return switch (coordinator.transitionStrategy) {
      DefaultTransitionStrategy.material => StackTransition.material(
        builder,
        restorationId: restorationId,
      ),
      DefaultTransitionStrategy.cupertino => StackTransition.cupertino(
        builder,
        restorationId: restorationId,
      ),
      DefaultTransitionStrategy.none => StackTransition.none(
        builder,
        restorationId: restorationId,
      ),
    };
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      NavigationStack<AppRoute>(
        path: window.stack,
        navigatorKey: coordinator.routerDelegate.navigatorKeyFor(window.stack),
        coordinator: coordinator,
        restorationId: 'demo-window-${window.id}',
        resolver: _page,
      ),
      ListenableBuilder(
        listenable: demo,
        builder: (context, _) => demo.follower(window),
      ),
    ],
  );
}

/// The demo's windows through a restart of the app — what Android and iOS
/// bring back after putting an app away: which devices had a window, and
/// which one the reader was in. It sits above the router, so the windows
/// are open again before the router restores their stacks and tabs by
/// their labels (`demo-B`, `demo-tabs-B`). A browser keeps none of it: a
/// refresh has the URL, which names the windows itself.
final class DemoWindowsRestoration extends StatefulWidget {
  const new({super.key, required this.windows, required this.child});

  final DemoWindows windows;
  final Widget child;

  @override
  State<DemoWindowsRestoration> createState() => _DemoWindowsRestorationState();
}

class _DemoWindowsRestorationState extends State<DemoWindowsRestoration>
    with RestorationMixin {
  final _open = RestorableStringN(null);

  @override
  String get restorationId => 'demo-windows';

  @override
  void initState() {
    super.initState();
    widget.windows.addListener(_save);
  }

  @override
  void didUpdateWidget(DemoWindowsRestoration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.windows, widget.windows)) return;
    oldWidget.windows.removeListener(_save);
    widget.windows.addListener(_save);
  }

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_open, 'open');
    final saved = _open.value;
    if (initialRestore && saved != null) widget.windows.restore(saved);
  }

  void _save() {
    if (mounted) _open.value = widget.windows.describe();
  }

  @override
  void dispose() {
    widget.windows.removeListener(_save);
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
