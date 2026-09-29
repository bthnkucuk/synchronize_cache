import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/demo/data/window_tab_memory.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';

// The demo's layouts and its index are in the main bundle — the site's
// sections name them — and the demo's screens name them from here.
export 'package:docs_example/features/demo/views/demo_layout.dart'
    show DemoIndexRoute, DemoLayout;

/// Keeps a window's screens and its device's session in step — from beside
/// the window's navigator, once the demo has started ([DemoLayout]).
///
/// The router's rules decide where a visitor may go; this decides what
/// happens when the session changes under a visitor who is already there.
///
/// - A session closes (a sign-out, a switch, "Forget"): its tabs and their
///   unsaved edits close with it — another user's items are not this one's.
/// - Nobody is signed in any more: the window gives way to the sign-in,
///   which will bring the reader back where they were (`?next=`).
/// - Somebody signed in while the sign-in was on screen: it gives way to
///   where they were going, opened the way its URL would be — a tab with
///   the window around it, a sheet over the tab it belongs to — in the
///   sign-in's place in the history.
/// - A window the router has not brought anything yet — opened beside the
///   focused one by a URL — starts at the tab it was on before a refresh
///   (its first, when the page kept none), or its sign-in, once its device
///   knows who was signed in there.
///
/// Only the window the reader is in goes through the router — its URL is
/// the address bar's. Any other window changes in place: nothing pulls the
/// reader out of the window they are in.
final class DemoView extends StatefulWidget {
  const new({super.key, required this.window});

  /// The window it keeps in step.
  final DemoWindow window;

  /// What the demo does in [window] when its session becomes [state].
  static Future<void> follow(DemoWindow window, SessionState state) async {
    if (!window.isOpen) return;
    final coordinator = DI.coordinator;
    final module = coordinator.module;
    final windows = module.windows;
    if (!state.signedIn) {
      // The session that closed takes its tabs and drafts along.
      window.tabs.closeOpened();
      window.drafts.clear();
    }
    final showing = showingIn(window);
    // The window the reader is in goes through the router, as the one
    // window always did: its URL is the address bar's.
    final routed = identical(windows.focused, window);
    if (showing == null) {
      // The router brings the focused window its first route.
      if (routed || state.opening != null || !window.session.isReady) return;
      window.stack.replaceAll([
        if (state.signedIn)
          DemoTabsLayout(window: window)
        else
          SignInRoute(next: SignInRequiredRule.nextOf(TodosTab())),
      ]);
      if (state.userId case final userId?) _restoreLastTab(window, userId);
      return;
    }
    if (state.signedIn) {
      if (showing is! SignInRoute) return;
      if (!routed) {
        window.stack.replaceAll([DemoTabsLayout(window: window)]);
        return;
      }
      final destination = await showing.destination(coordinator);
      await windows.run(window, () async {
        window.stack.remove(showing);
        await coordinator.recover(destination);
      }, historyIntent: .replace);
    } else if (state.opening == null && showing is RequiresSignIn) {
      final next = SignInRequiredRule.nextOf(showing);
      if (!routed) {
        window.stack.replaceAll([SignInRoute(next: next)]);
        return;
      }
      await windows.run(window, () async {
        window.stack.reset();
        await coordinator.navigate(SignInRoute(next: next));
      }, historyIntent: .replace);
    }
  }

  /// A window a refresh brought back beside the focused one: the tab it
  /// was last on, as the page kept it ([WindowTabMemory]) — it used to
  /// come back at its first tab.
  static void _restoreLastTab(DemoWindow window, String userId) {
    final saved = WindowTabMemory.recall(windowTabKey(window.id, userId));
    final uri = saved == null ? null : Uri.tryParse(saved);
    if (uri == null) return;
    final route = DI.coordinator.module.routeNow(uri);
    if (route is DemoTab) unawaited(window.tabs.navigate(route));
  }

  /// Keeps the tab [window] is on, for a refresh ([_restoreLastTab]).
  static void rememberTab(DemoWindow window) {
    if (!window.isOpen) return;
    final userId = window.session.value.userId;
    final tab = window.tabs.stack.isEmpty ? null : window.tabs.activeRoute;
    if (userId == null || tab is! DemoTab) return;
    final uri = tab.toUri();
    final own = StickyQuery.strip(uri.queryParameters);
    WindowTabMemory.remember(
      windowTabKey(window.id, userId),
      Uri(path: uri.path, queryParameters: own.isEmpty ? null : own).toString(),
    );
  }

  /// The demo's route on screen in [window]: the top of its stack, or the
  /// tab its window shows.
  static AppRoute? showingIn(DemoWindow window) {
    final top = window.stack.activeRoute;
    return top is DemoTabsLayout ? window.tabs.activeRoute : top;
  }

  @override
  State<DemoView> createState() => _DemoViewState();
}

class _DemoViewState extends State<DemoView> {
  late final DemoWindows _windows = DI.coordinator.module.windows;
  late final SessionCubit _session = widget.window.session;
  late bool _focused = _isFocused;

  bool get _isFocused => identical(_windows.focused, widget.window);

  @override
  void initState() {
    super.initState();
    _windows.addListener(_windowsChanged);
    widget.window.tabs.addListener(_tabsChanged);
    // Once the device knows who was signed in there: a window opened
    // beside the focused one starts where its session says.
    unawaited(_session.ready.then((_) => _follow()));
  }

  void _follow() {
    if (!mounted) return;
    unawaited(DemoView.follow(widget.window, _session.value));
  }

  /// The reader came into this window: what waited for them — the sign-in
  /// of a session that closed meanwhile — happens now, through the router.
  void _windowsChanged() {
    final focused = _isFocused;
    if (focused && !_focused) _follow();
    _focused = focused;
  }

  void _tabsChanged() => DemoView.rememberTab(widget.window);

  @override
  void dispose() {
    _windows.removeListener(_windowsChanged);
    widget.window.tabs.removeListener(_tabsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocSignalListener<SessionCubit, SessionState>(
        bloc: _session,
        listenWhen: (previous, current) =>
            !identical(previous.session, current.session) ||
            previous.opening != current.opening,
        listener: (context, state) =>
            unawaited(DemoView.follow(widget.window, state)),
        child: const SizedBox.shrink(),
      );
}
