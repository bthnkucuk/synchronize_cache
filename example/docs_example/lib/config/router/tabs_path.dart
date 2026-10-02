import 'package:docs_example/config/router/branch_stack.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The open tabs of a window, like a browser's: the [pinned] ones first and
/// for good, then one tab per item that was opened — a todo, a note, a page
/// of the lab — each at most once. One tab is active: its route is the
/// path's [activeRoute], and so its URL is the address bar's.
///
/// The manifest declares the layout of these tabs as a `.stack()` layout:
/// its children are unbounded and known only by their `parentId`, which is
/// what a dynamic set of tabs is. zenrouter 3's manifest kinds are a sealed
/// set (stack, indexed, branched) and describe the URI graph; the path a
/// layout is bound to at run time is the app's. Nothing compares the two:
/// `bindLayout` registers the layout's constructor, `RouteLayout.buildPath`
/// looks the path's builder up by [pathKey] (registered with
/// `defineLayoutBuilder`), and the coordinator's navigation works on any
/// [StackPath] — through [StackNavigatable.navigate] and [activateRoute]
/// for a path that is not one of its own mutable stacks.
///
/// Why not zenrouter's [StackMutatable], as the zenrouter author's own
/// `TabsPath` example does: in zenrouter 3 the coordinator drives a mutable
/// path through its internal commit contract, whose `navigate` pops every
/// route above the one it finds — navigating to a pinned tab would close
/// every item tab after it — and `coordinator.pop()` pops the deepest
/// mutable path with two routes or more, so a system back would close the
/// last tab. A tab is neither pushed nor popped: it is opened, activated and
/// closed, and only [close] closes one.
///
/// Why not a [BranchedStackPath]: its branches are fixed when it is made,
/// so a tab per opened todo cannot be a branch; the open items would be UI
/// state over one stack per section, and two open todos would share the
/// todos' stack — switching between them would pop one and push the other,
/// and neither would keep its state.
///
/// The pinned tabs may come later than the path ([pin]): the demo's are
/// routes of the demo's part, which the web build downloads the first time
/// the demo opens, while the path is the coordinator's from the start.
final class TabsPath<T extends RouteUnique> extends StackPath<T>
    with
        ChangeNotifier,
        StackNavigatable<T>,
        RestorablePath<T, Object?, TabsSnapshot<T>> {
  new _(
    List<T> pinned, {
    required super.coordinator,
    required String label,
    this._fallback,
  }) : _pinnedCount = pinned.length,
       super([], debugLabel: label) {
    bindStack(pinned);
  }

  /// A path of [pinned] tabs, the first of them active, that [coordinator]
  /// navigates. [fallback] is where closing the only item tab goes — see
  /// [close]. Without [pinned] the tabs are pinned later, with [pin].
  factory createWith({
    required Coordinator coordinator,
    required String label,
    List<T> pinned = const [],
    T? Function(T closed)? fallback,
  }) => TabsPath._(
    pinned,
    coordinator: coordinator,
    label: label,
    fallback: fallback,
  );

  /// The key [RouteLayout.buildPath] finds the tabs' builder by; registered
  /// with `defineLayoutBuilder(TabsPath.key, …)`.
  static const key = PathKey('TabsPath');

  @override
  PathKey get pathKey => key;

  /// How many tabs at the start are pinned: never closed, never moved.
  int get pinnedCount => _pinnedCount;
  int _pinnedCount;

  /// The tab that closing the last item tab activates when the tab it was
  /// opened from is not open any more — its section, rather than whichever
  /// pinned tab happens to sit next to it. `null`, or a tab that is not
  /// open: the neighbour.
  T? Function(T closed)? get fallback => _fallback;
  T? Function(T closed)? _fallback;

  /// The tab that was active when each tab was opened: where closing it
  /// goes back to, as a browser does.
  final Map<T, T> _openers = Map.identity();

  int _active = 0;

  /// The position of the active tab.
  int get activeIndex => _active;

  /// Pins [tabs] before the tabs that are open — the active tab stays the
  /// active one — and makes [fallback] where closing the only item tab
  /// goes: for a path whose pinned tabs come later than the path. Once.
  void pin(List<T> tabs, {T? Function(T closed)? fallback}) {
    assert(_pinnedCount == 0, 'The tabs of $debugLabel are pinned already.');
    final open = stack;
    _pinnedCount = tabs.length;
    _fallback = fallback ?? _fallback;
    _setAndNotify([...tabs, ...open], open.isEmpty ? 0 : _active + tabs.length);
  }

  /// The pinned tabs, in order.
  List<T> get pinned => stack.sublist(0, pinnedCount);

  /// The tabs opened after the pinned ones, in order.
  List<T> get opened => stack.sublist(pinnedCount);

  /// Whether [route] is one of the pinned tabs.
  bool isPinned(T route) {
    final index = stack.indexOf(route);
    return index != -1 && index < pinnedCount;
  }

  /// The active tab; `null` only before any tab is there.
  @override
  T? get activeRoute {
    final tabs = stack;
    return tabs.isEmpty ? null : tabs[_active];
  }

  /// Opens [route]: activates the tab equal to it, or adds it after the
  /// last tab and activates it. What the coordinator does to reach a tab —
  /// a push, a navigate, a URL.
  @override
  Future<void> activateRoute(T route) async => _openOrActivate(route);

  /// The browser's back and forward, and every link: the same as
  /// [activateRoute] — a tab that is open is activated, never duplicated,
  /// and no other tab closes.
  @override
  Future<void> navigate(T route) async => _openOrActivate(route);

  void _openOrActivate(T route) {
    final tabs = stack;
    final index = tabs.indexOf(route);
    if (index == -1) {
      if (tabs.isNotEmpty) _openers[route] = tabs[_active];
      _setAndNotify([...tabs, route], tabs.length);
      return;
    }
    final open = tabs[index];
    final before = open.toUri();
    // The open tab takes what the new instance carries — a search tab's
    // query — and the new one, unused, is let go.
    open.onUpdate(route);
    if (!open.deepEquals(route)) route.onDiscard();
    if (index != _active || open.toUri() != before) {
      _active = index;
      notifyListeners();
    }
  }

  /// Activates the tab at [index], as a click on it does.
  void activateAt(int index) {
    RangeError.checkValidIndex(index, stack);
    if (index == _active) return;
    _active = index;
    notifyListeners();
  }

  /// Closes the tab equal to [route]; a pinned tab or one that is not open
  /// stays, and false says so.
  ///
  /// Closing the active tab activates its right-hand neighbour, or the
  /// left-hand one when it was the last — unless that one is pinned: then
  /// the tab it was opened from, when that is still open, so a todo opened
  /// from the search goes back to the search (QA 2026-09-28 #11) and one
  /// opened from the list to the list; else [fallback] decides. Closing
  /// another tab leaves the active one active.
  bool close(T route) {
    final tabs = stack;
    final index = tabs.indexOf(route);
    if (index < pinnedCount) return false;
    final closing = tabs[index];
    final next = [...tabs]..removeAt(index);
    var active = _active;
    if (index == _active) {
      if (index < next.length) {
        active = index;
      } else if (index - 1 >= pinnedCount) {
        active = index - 1;
      } else {
        final opener = _openers[closing];
        final instead =
            opener != null && next.any((tab) => identical(tab, opener))
            ? opener
            : _fallback?.call(closing);
        final at = instead == null ? -1 : next.indexOf(instead);
        active = at == -1 ? index - 1 : at;
      }
    } else if (index < _active) {
      active = _active - 1;
    }
    _openers.remove(closing);
    closing.onDiscard();
    _setAndNotify(next, active);
    return true;
  }

  /// Back to the pinned tabs, the first active: the opened ones close —
  /// what zenrouter's `replace` asks of every path.
  @override
  void reset() {
    final tabs = stack;
    if (tabs.length == pinnedCount && _active == 0) return;
    _closeOpenedAndNotify(active: 0);
  }

  /// Closes the opened tabs; a pinned tab that was active stays active, and
  /// the first one is otherwise. What a switch of user does: another
  /// user's items are not this one's.
  void closeOpened() {
    if (stack.length == pinnedCount) return;
    _closeOpenedAndNotify(active: _active < pinnedCount ? _active : 0);
  }

  void _closeOpenedAndNotify({required int active}) {
    final tabs = stack;
    for (final closing in tabs.skip(pinnedCount)) {
      closing.onDiscard();
    }
    _openers.clear();
    _setAndNotify(tabs.sublist(0, pinnedCount), active);
  }

  void _setAndNotify(List<T> tabs, int active) {
    bindStack(tabs);
    _active = active;
    notifyListeners();
  }

  // --- Restoration: the opened tabs as their URLs, and which one is active.

  @override
  Object? serialize() => {
    'opened': [
      for (final route in stack.skip(pinnedCount))
        RestorableConverter.serializeRoute(route),
    ],
    'active': _active,
  };

  @override
  TabsSnapshot<T> deserialize(Object? data) {
    final map = (data! as Map).cast<String, Object?>();
    final coordinator = this.coordinator! as Coordinator;
    return TabsSnapshot(
      opened: [
        for (final raw in (map['opened']! as List).cast<Object>())
          RestorableConverter.deserializeRoute(
            raw,
            parseRouteFromUri: coordinator.parseRouteFromUriSync,
            createLayoutParent: coordinator.createLayoutParent,
            decodeLayoutKey: coordinator.decodeLayoutKey,
            getRestorableConverter: coordinator.getRestorableConverter,
          ) as T,
      ],
      active: map['active']! as int,
    );
  }

  /// Puts the tabs back as they were saved — in the first frame of a
  /// restart, under the router that listens to this path: so without
  /// telling anybody, as zenrouter's own paths restore. The router reads
  /// them as it builds, and the coordinator's restoration navigates to the
  /// active route next. (Told, the router was asked to build again while it
  /// was building: Android's restart after the app's process died reported
  /// it — the Android round's A5.)
  @override
  void restore(TabsSnapshot<T> data) {
    final tabs = [...pinned, ...data.opened];
    bindStack(tabs);
    _active = tabs.isEmpty ? 0 : data.active.clamp(0, tabs.length - 1);
  }
}

/// What restoration keeps of a [TabsPath]: the tabs opened after the pinned
/// ones, and the active one's position.
@immutable
final class TabsSnapshot<T extends RouteUnique> {
  const new({required this.opened, required this.active});

  final List<T> opened;
  final int active;
}

/// The content of a [TabsPath]'s tabs: every open tab built and kept — its
/// scroll position, what was typed in it — the active one shown. The others
/// are laid out of sight with their tickers stopped, so a hidden tab never
/// asks for a frame.
///
/// Every tab has a [PrimaryScrollController] of its own. On a phone every
/// vertical list without a controller takes the primary one, and the
/// page's under the lists of five kept tabs would be one controller with
/// five positions — which a scrollbar refuses to paint. Handing the page's
/// to the active tab alone would not do either: a list wraps itself
/// differently with a primary controller than without one, and would lose
/// its offset each time its tab is hidden.
///
/// Registered as the path's builder: `defineLayoutBuilder(TabsPath.key,
/// TabsPathView.builder)`; the layout's `buildPath` returns it.
final class TabsPathView<T extends RouteUnique> extends StatelessWidget {
  const new({super.key, required this.path, required this.coordinator});

  /// The builder zenrouter's `RouteLayout.buildPath` calls for a [TabsPath].
  static Widget builder(
    CoordinatorCore coordinator,
    StackPath<RouteUnique> path,
    RouteLayout<RouteUnique>? layout,
  ) => TabsPathView<RouteUnique>(
    path: path as TabsPath<RouteUnique>,
    coordinator: coordinator as Coordinator,
  );

  final TabsPath<T> path;
  final Coordinator coordinator;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: path,
    builder: (context, _) {
      final tabs = path.stack;
      final active = path.activeIndex;
      return IndexedStack(
        index: active,
        sizing: StackFit.expand,
        children: [
          for (final (index, tab) in tabs.indexed)
            KeyedSubtree(
              // The instance, not its URL: a search tab's URL changes as it
              // is typed into, and its state must stay.
              key: ObjectKey(tab),
              child: TickerMode(
                enabled: index == active,
                child: HeldWhileHidden(
                  hidden: index != active,
                  child: _TabContent(tab: tab, coordinator: coordinator),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// One tab's route, built under a scroll controller of its own.
class _TabContent extends StatefulWidget {
  const new({required this.tab, required this.coordinator});

  final RouteUnique tab;
  final Coordinator coordinator;

  @override
  State<_TabContent> createState() => _TabContentState();
}

class _TabContentState extends State<_TabContent> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PrimaryScrollController(
    controller: _scroll,
    child: Builder(
      builder: (context) => widget.tab.build(widget.coordinator, context),
    ),
  );
}
