import 'dart:async';
import 'dart:math' as math;

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:zenrouter/zenrouter.dart';

/// What a window's stack and tabs are made with: the route module's paths,
/// labelled after the window's device.
typedef DemoWindowPaths = ({
  NavigationPath<AppRoute> stack,
  TabsPath<AppRoute> tabs,
});

/// One window of the demo on the page: one device, with everything that is
/// that window's alone — its stack (the sign-in, or the window with the
/// sheets and dialogs over it), its tabs, its chrome (maximized, the
/// sidebar's fold), the unsaved edits of its tabs and the messages its
/// sheets leave for it.
///
/// The device's session — its databases, its sync engine, its live feed —
/// is the demo's part's (`DI.sessions`), keyed by the device.
final class DemoWindow {
  new _({
    required this.device,
    required this.page,
    required DemoWindowPaths paths,
  }) : stack = paths.stack,
       tabs = paths.tabs;

  /// The device this window is.
  final Device device;

  /// Whether this is the page's own device: the one its URL named when it
  /// was opened (`?device=`), else A. Its settings are the site's own
  /// device database.
  final bool page;

  /// The sign-in, or the window with the sheets and dialogs over it.
  final NavigationPath<AppRoute> stack;

  /// The window's tabs: the sections pinned, then the items opened.
  final TabsPath<AppRoute> tabs;

  /// Maximized or in the page, and the reader's fold of the sidebar.
  final chrome = DemoWindowCubit();

  /// The unsaved edits of the window's tabs.
  final drafts = DemoDrafts();

  /// What a sheet or a dialog of this window leaves for it to say once it
  /// is closed.
  final messages = DemoMessages();

  /// Whether a conflict of this window's device waits for an answer — asked
  /// only in the window the reader is in; the switcher marks a window out
  /// of sight that waits ("Needs you"), as its own pill does.
  final needsYou = ValueNotifier<bool>(false);

  /// The device's id: `A`, `B`…
  String get id => device.id;

  bool _open = true;

  /// Whether the window is on the page: false once it was closed.
  bool get isOpen => _open;

  /// Closes what the window keeps; its paths too, unless the router
  /// disposes them ([paths] false: the app is going away).
  Future<void> _close({bool paths = true}) async {
    _open = false;
    await chrome.close();
    await drafts.close();
    await messages.close();
    needsYou.dispose();
    if (!paths) return;
    stack.dispose();
    tabs.dispose();
  }

  @override
  String toString() => 'DemoWindow($id)';
}

/// A window's channel for what its reader is told: a sheet or a dialog over
/// the window that finishes its work after it closed — a delete confirmed,
/// a conflict settled — [send]s its message here, and the window shows it
/// among its own toasts.
final class DemoMessages {
  final StreamController<Message> _controller =
      StreamController<Message>.broadcast(sync: true);

  /// Tells the window's reader [message].
  void send(Message message) {
    if (!_controller.isClosed) _controller.add(message);
  }

  /// Every message sent, in order.
  Stream<Message> get stream => _controller.stream;

  Future<void> close() => _controller.close();
}

/// The windows of the demo on this page — one device each, so the sync
/// between devices can be watched: a todo ticked in window A shows in
/// window B through the backend and its live feed.
///
/// The router drives one window at a time, [focused]: the demo's layout
/// resolves to its stack, and the address bar is its route, with the
/// windows in the sticky query — `?device=A&devices=B,C` ([sticky]). Focus
/// follows the reader (a tap, the keyboard) and every URL the browser
/// brings ([follow]); a focus change is a navigation transaction of its
/// own ([focus]). A navigation that has to reach a given window runs as a
/// transaction that focuses it first ([run]): the coordinator queues
/// transactions, so a tap on another window never lands in the middle of
/// one.
///
/// At most [max] windows, and never two of one device: two engines on one
/// database would each push its outbox and pull every wake. The last
/// window is never closed: its close goes back to the site, as the one
/// window always did.
final class DemoWindows extends ChangeNotifier {
  /// The page's own device's window, and no other. [paths] makes a
  /// window's stack and tabs; [coordinator] is the router they belong to.
  new({required this.page, required this._coordinator, required this._paths}) {
    final first = DemoWindow._(
      device: page,
      page: true,
      paths: _paths(page, page: true),
    );
    _windows.add(first);
    _recent.add(first);
    _focused = first;
    StickyQuery.followWindows(sticky);
  }

  /// At most this many windows on a page: three phones side by side on a
  /// desktop.
  static const max = 3;

  /// The page's own device: `?device=` in the URL it was opened at, else A.
  final Device page;

  final BaseCoordinator<AppRoute> _coordinator;
  final DemoWindowPaths Function(Device device, {required bool page}) _paths;

  final List<DemoWindow> _windows = [];
  final List<DemoWindow> _recent = [];
  late DemoWindow _focused;

  /// The windows whose paths this registry forwards to the router: every
  /// one but the page's first, whose paths the router lists and follows
  /// itself from its start.
  final Set<DemoWindow> _followed = Set.identity();

  final List<void Function(DemoWindow window)> _onOpened = [];
  final List<Future<void> Function(DemoWindow window)> _onClosed = [];

  /// The open windows, in the order they are shown: by device.
  List<DemoWindow> get all => List.unmodifiable(_windows);

  /// The window the reader is in: its route is the address bar's.
  DemoWindow get focused => _focused;

  /// The window the router's navigations go to — the focused one: where
  /// the reader is, and whose route the address bar says. (A window the
  /// reader is not in changes in place, without the router.)
  DemoWindow get target => _focused;

  /// The open windows, the most recently focused first.
  List<DemoWindow> get recent => List.unmodifiable(_recent);

  /// Whether no other window may be opened.
  bool get full => _windows.length >= max;

  /// The window of the device [id], if it is open.
  DemoWindow? byId(String id) {
    for (final window in _windows) {
      if (window.id == id) return window;
    }
    return null;
  }

  /// The window whose stack or tabs [path] is.
  DemoWindow? ofPath(StackPath<RouteTarget>? path) {
    if (path == null) return null;
    for (final window in _windows) {
      if (identical(window.stack, path) || identical(window.tabs, path)) {
        return window;
      }
    }
    return null;
  }

  /// The device a new window gets: the first id from A that no window has;
  /// `null` when [full].
  Device? get nextDevice => freeDevices.firstOrNull;

  /// The devices a window can still be opened for, in order: the first free
  /// ids from A, as many as the page has room for.
  List<Device> get freeDevices => [
    for (var code = 'A'.codeUnitAt(0); code <= 'Z'.codeUnitAt(0); code++)
      if (byId(String.fromCharCode(code)) == null)
        Device(String.fromCharCode(code)),
  ].take(max - _windows.length).toList();

  /// Calls [listener] with every window opened from now on.
  void whenOpened(void Function(DemoWindow window) listener) =>
      _onOpened.add(listener);

  /// Calls [listener] with every window closed from now on, once its
  /// screens are gone.
  void whenClosed(Future<void> Function(DemoWindow window) listener) =>
      _onClosed.add(listener);

  /// What the windows add to every URL: the focused device and the others
  /// — nothing while the page shows its own device's window alone.
  Map<String, String> sticky() {
    if (_windows.length < 2 && _focused.device == page) return const {};
    return {
      'device': _focused.id,
      if (_windows.length > 1)
        'devices': [
          for (final window in _windows)
            if (!identical(window, _focused)) window.id,
        ].join(','),
    };
  }

  /// The open windows and the focused one, as a restart keeps them:
  /// `A,B,C|B`.
  String describe() =>
      '${[for (final window in _windows) window.id].join(',')}|${_focused.id}';

  /// Opens the windows [saved] names ([describe]) and focuses the one it
  /// says — a restart of the app bringing them back, before the router
  /// restores their stacks and tabs.
  void restore(String saved) {
    final parts = saved.split('|');
    for (final raw in parts.first.split(',')) {
      if (Device.tryParse(raw) case final device?) open(device);
    }
    if (parts.length > 1) {
      if (byId(parts[1]) case final window?) _focus(window);
    }
  }

  /// Opens a window for [device] — or finds the open one. Nothing is
  /// focused and nothing navigated: [follow] and [openNext] do that. `null`
  /// when the page has [max] windows already.
  DemoWindow? open(Device device) {
    final open = byId(device.id);
    if (open != null) return open;
    if (full) return null;
    _closedIds.remove(device.id);
    final window = DemoWindow._(
      device: device,
      page: device == page,
      paths: _paths(device, page: device == page),
    );
    // The router follows every path of every window: a change in the
    // focused one is a navigation it publishes.
    window.stack.addListener(_pathChanged);
    window.tabs.addListener(_pathChanged);
    _followed.add(window);
    _windows
      ..add(window)
      ..sort((a, b) => a.id.compareTo(b.id));
    _recent.add(window);
    for (final listener in _onOpened) {
      listener(window);
    }
    _changed();
    return window;
  }

  /// Opens a window for the next free device ([nextDevice]), focused, at
  /// [first] — its first tab, or where its sign-in sends it: one step of
  /// the history. Nothing when the page has [max] windows already.
  Future<DemoWindow?> openNext(AppRoute Function() first) =>
      openDevice(null, first);

  /// Opens a window for [device] — the next free one when `null` — focused,
  /// at [first]: one step of the history. A device with a window already
  /// is focused and taken there; nothing when the page is [full].
  Future<DemoWindow?> openDevice(
    Device? device,
    AppRoute Function() first,
  ) async {
    DemoWindow? opened;
    await _coordinator.runNavigationTransaction(() async {
      // Which device is free is decided in the transaction: two presses in
      // a row open two devices, not one twice.
      final which = device ?? nextDevice;
      if (which == null) return;
      final window = opened = open(which);
      if (window == null) return;
      _focus(window);
      await _coordinator.navigate(first());
    }, historyIntent: NavigationHistoryIntent.push);
    return opened;
  }

  /// The windows a URL names — `?device=` and `&devices=` — open, and the
  /// `device=` one focused: what a link, a refresh or the browser's back
  /// brings. A URL that names no device names the page's own. A URL never
  /// closes a window, and never opens more than [max].
  ///
  /// A device whose window was closed on this page comes back when the
  /// browser goes back to an entry that had it — an undo of the close —
  /// and says so ([WindowReopenedMessage]): it used to come back without a
  /// word (multi-window review 2026-09-29). Closing it by the URL
  /// instead would drop its tabs and drafts on a back.
  void follow(Uri uri) {
    final query = uri.queryParameters;
    final named = Device.tryParse(query['device']) ?? page;
    final reopened = <Device>[];
    DemoWindow? openNamed(Device device) {
      final wasClosed =
          byId(device.id) == null && _closedIds.contains(device.id);
      final window = open(device);
      if (window != null && wasClosed) {
        _closedIds.remove(device.id);
        reopened.add(device);
      }
      return window;
    }

    final window = openNamed(named);
    for (final raw in (query['devices'] ?? '').split(',')) {
      if (Device.tryParse(raw) case final other?) openNamed(other);
    }
    if (window != null) _focus(window);
    if (reopened.isNotEmpty) WindowReopenedMessage(reopened).send();
  }

  /// The devices whose window was closed on this page, and not opened
  /// again since.
  final Set<String> _closedIds = {};

  /// Makes [window] the one the reader is in — a tap on it, the keyboard
  /// in it: the address bar says its route from now on, in place of the
  /// history entry (no step of its own).
  Future<void> focus(DemoWindow window) {
    if (identical(window, _focused) || !window.isOpen) return Future.value();
    return _coordinator.runNavigationTransaction(
      () => _focus(window),
      historyIntent: NavigationHistoryIntent.replace,
    );
  }

  /// Runs [navigation] in [window] — focused first, the router's window —
  /// as one navigation transaction: what a sheet or a dialog of that window
  /// does when it closes, whatever the reader did meanwhile.
  Future<void> run(
    DemoWindow window,
    FutureOr<void> Function() navigation, {
    NavigationHistoryIntent historyIntent = NavigationHistoryIntent.automatic,
  }) => _coordinator.runNavigationTransaction(() async {
    if (!window.isOpen) return;
    _focus(window);
    await navigation();
  }, historyIntent: historyIntent);

  /// Closes [window]: its screens go, then its session and its paths. The
  /// focus goes to the window after it, or before it when it was the last.
  /// The last window is not closed — false says so: its close is the way
  /// back to the site.
  Future<bool> close(DemoWindow window) async {
    if (!window.isOpen || _windows.length < 2) return false;
    await _coordinator.runNavigationTransaction(() {
      final index = _windows.indexOf(window);
      _closedIds.add(window.id);
      _windows.remove(window);
      _recent.remove(window);
      _unfollow(window);
      if (identical(_focused, window)) {
        _focus(_windows[math.min(index, _windows.length - 1)]);
      }
      _changed();
    }, historyIntent: NavigationHistoryIntent.replace);
    // Its navigator and screens go with the next frame; then nothing
    // listens to its session or its paths any more.
    await SchedulerBinding.instance.endOfFrame;
    for (final listener in _onClosed) {
      await listener(window);
    }
    await window._close();
    return true;
  }

  void _focus(DemoWindow window) {
    if (identical(window, _focused)) return;
    final before = _focused;
    _focused = window;
    _recent
      ..remove(window)
      ..insert(0, window);
    // A maximized window is the one the reader is in: the one they left
    // goes back in the page.
    if (before.isOpen && before.chrome.value.maximized) {
      before.chrome.setMaximized(false);
    }
    _changed();
  }

  /// The windows changed: the address bar says so, and whoever draws them.
  void _changed() {
    _coordinator.markNeedRebuild();
    notifyListeners();
  }

  void _pathChanged() => _coordinator.markNeedRebuild();

  void _unfollow(DemoWindow window) {
    if (!_followed.remove(window)) return;
    window.stack.removeListener(_pathChanged);
    window.tabs.removeListener(_pathChanged);
  }

  /// Closes what every window keeps — the app is going away. Their paths
  /// are the router's to dispose: it lists them.
  Future<void> closeAll() async {
    for (final window in _windows) {
      await window._close(paths: false);
    }
  }

  /// Stops following the windows and being the sticky query's — the app is
  /// going away.
  @override
  void dispose() {
    if (StickyQuery.follows(sticky)) StickyQuery.followWindows(null);
    for (final window in [..._followed]) {
      _unfollow(window);
    }
    super.dispose();
  }
}

/// A device whose window was closed came back with the page the browser
/// went back (or forward) to: it had that window open.
final class WindowReopenedMessage extends Message with HasToastDetail {
  new(List<Device> devices)
    : super(
        '${devices.map((device) => device.label).join(' and ')} '
        'opened again',
        importance: MessageImportance.info,
        code: 'window-reopened',
      );

  @override
  String get detail =>
      'The page the browser went back to had its window open. Its close '
      'button closes it again.';
}
