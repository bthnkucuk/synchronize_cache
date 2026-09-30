import 'dart:ui';

import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// When the browser tells the page that the element with its focus went —
/// removed from the page with the node it stood for — if it tells at all.
enum LossTold {
  /// In the same turn: the element's `focusout`.
  atOnce,

  /// A turn later — the order a browser's `focusout` task may take.
  aTurnLater,

  /// Never: a removed element takes the focus with it in silence (no
  /// `blur`, no `focusout`), and the view goes on believing it has it.
  never,
}

/// What a browser does with the app when its accessibility tree is on —
/// the part of it the focus contract meets (QA round 3's N13, N18, N19;
/// round 4's N18, N31, where the app's own tests, with the tree off, saw
/// nothing wrong). Modelled on the web engine's source (3.47.3,
/// `semantics/focusable.dart`, `route.dart`, `semantics.dart`,
/// `view_focus_binding.dart`) and Flutter's `widgets/view.dart`.
///
/// With the tree on, every node of the semantics tree is an element of the
/// page (`<flt-semantics>`), and the browser's focus ([domFocus]) is on one
/// of them, or on the page's body (`null`):
///
/// - **a click** focuses the element under the pointer first — a node that
///   can be focused sends `SemanticsAction.focus`, and the framework moves
///   its focus there — then clicks it: `SemanticsAction.tap` ([click]);
/// - the engine moves the browser's focus **only when a node's focus
///   changes**: a focusable node the framework marks focused, which it had
///   not told its element before (`AccessibilityFocusManager.changeFocus`
///   remembers the last word per element; a node that leaves the tree and
///   comes back is a new element). A node that stays focused while the
///   browser's focus went elsewhere does not take it back, and a focus
///   scope, which is no node, moves nothing;
/// - **a route node that appears** (`scopesRoute`) while no node asked for
///   the focus in that update gets its default: the first node, depth
///   first in traversal order, that is focusable or a leaf with a label —
///   a dialog's title (`SemanticRouteBase._setDefaultFocus`). A route
///   without a route node (a sheet whose route builds none) gets nothing,
///   and so does a node whose role the engine takes before `scopesRoute`
///   ([isRoute]): a menu (`SemanticMenu`) focuses nothing by itself — the
///   first model gave its heading the focus (QA round 6: a menu opened by
///   a click left the browser's focus on the body);
/// - when **the element with the focus goes** — its node left the tree, a
///   route covered it or closed — the page's body has the focus, and the
///   view may be told it lost it ([lossTold]): `ViewFocusEvent`, unfocused,
///   and the framework parks its focus on the root scope, where no key is
///   heard;
/// - when **the element with the focus moves** — it, or an element it is
///   in, has a new parent: the engine moves a node's element into its new
///   parent's container (`insertBefore`), a DOM move — the browser blurs it
///   as if it went, and the engine does not focus it again (its last word
///   to it has not changed). A text field is focused again by the engine's
///   text editing, and the browser selects its whole text: the next key
///   replaces it ([movedFocus], [caretsLost]; QA round 5's N34 — a
///   tooltip's box at the root of the tree put the page's container under
///   a new node, after a route closed as much as any time; proposal UI-7).
///   A change of order among the same parent's children is not modelled;
/// - when the browser's focus comes into the view while the view had none —
///   an element focused by the engine, or the framework asking for the
///   view's focus (a node took it while the view had none) — the view is
///   focused (`ViewFocusEvent`, focused, forward), and the framework's
///   `View` hands the focus to the first node of the page.
///
/// [settle] pumps and then does all of that after every frame.
final class WebA11y {
  new(this.tester) : _handle = tester.ensureSemantics() {
    AppPageFocus.debugHas = () => pageHasFocus;
    AppRouteFocusTrap.debugWeb = true;
  }

  final WidgetTester tester;
  final SemanticsHandle _handle;

  /// Whether the page's document keeps the browser's focus — what a click
  /// on an element does, as opposed to a click in the address bar.
  bool pageHasFocus = true;

  /// The node whose element has the browser's focus; `null`: the page's
  /// body (`document.activeElement` is `BODY`).
  int? domFocus;

  /// Whether the Flutter view has the browser's focus, as the engine
  /// believes.
  bool viewFocused = true;

  /// When the browser says that the element with its focus went.
  LossTold lossTold = LossTold.atOnce;

  /// Round C's name for [LossTold.aTurnLater].
  bool get lossToldLater => lossTold == LossTold.aTurnLater;
  set lossToldLater(bool value) =>
      lossTold = value ? LossTold.aTurnLater : LossTold.atOnce;

  bool _lossPending = false;

  /// The route nodes seen so far.
  final Set<int> _routes = {};

  /// The engine's last word to each focusable node's element — focused or
  /// not; forgotten when the node leaves the tree.
  final Map<int, bool> _told = {};

  /// Each element's parent after the last update: an element whose node
  /// has another parent now was moved.
  Map<int, int?> _parents = {};

  /// The elements a DOM move took the browser's focus from, in order.
  final List<int> movedFocus = [];

  /// The text fields a DOM move made the browser select whole, in order.
  final List<int> caretsLost = [];

  SemanticsOwner get _owner =>
      tester.binding.renderViews.first.owner!.semanticsOwner!;

  static bool _focusable(SemanticsData data) =>
      data.flagsCollection.isFocused != Tristate.none;

  static bool _clickFocuses(SemanticsData data) =>
      _focusable(data) && data.hasAction(SemanticsAction.focus);

  static bool _focused(SemanticsData data) =>
      data.flagsCollection.isFocused == Tristate.isTrue &&
      data.flagsCollection.isEnabled != Tristate.isFalse;

  /// Whether the engine makes [data]'s element a route — a route, a dialog,
  /// an alert dialog (`SemanticRouteBase`), which gives a default focus
  /// when it appears. The engine picks a node's role from its `role` first,
  /// then from its flags in an order where `scopesRoute` comes late
  /// (`SemanticsObject._getEngineSemanticsRole`): a menu, a button, a text
  /// field that scopes a route is a menu, a button, a text field.
  static bool isRoute(SemanticsNode node) {
    final data = node.getSemanticsData();
    switch (data.role) {
      case SemanticsRole.dialog || SemanticsRole.alertDialog:
        return true;
      // The roles the engine does not implement fall back to the flags.
      case SemanticsRole.none ||
          SemanticsRole.dragHandle ||
          SemanticsRole.spinButton ||
          SemanticsRole.comboBox ||
          SemanticsRole.tooltip ||
          SemanticsRole.hotKey:
        break;
      default:
        return false;
    }
    final flags = data.flagsCollection;
    final tappable = data.hasAction(SemanticsAction.tap);
    final heading =
        data.headingLevel != 0 ||
        (flags.isHeader && data.label.isNotEmpty && !node.hasChildren);
    return flags.scopesRoute &&
        !heading &&
        !flags.isTextField &&
        !data.hasAction(SemanticsAction.increase) &&
        !data.hasAction(SemanticsAction.decrease) &&
        !(flags.isImage && !tappable && !flags.isButton) &&
        flags.isChecked == CheckedState.none &&
        flags.isToggled == Tristate.none &&
        !flags.isLink &&
        !flags.isButton &&
        !flags.hasImplicitScrolling;
  }

  /// The nodes that are elements of the page: a node merged into its
  /// parent (a `MergeSemantics`, a button's label) is part of the parent's
  /// element, not one of its own.
  Iterable<SemanticsNode> _all() sync* {
    final root = _owner.rootSemanticsNode;
    if (root == null) return;
    final stack = [root];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      yield node;
      final children = <SemanticsNode>[];
      node.visitChildren((child) {
        if (!child.isMergedIntoParent) children.add(child);
        return true;
      });
      stack.addAll(children.reversed);
    }
  }

  /// The node of [finder]'s semantics — what its element stands for.
  int nodeOf(Finder finder) => tester.getSemantics(finder).id;

  /// The node [focus] is told on: the element of the page that stands for
  /// the stop. From the render object of the focus's widget: the first node
  /// at or above it, as `tester.getSemantics` finds it (a control's focus
  /// merged into its node) — or, when that one does not tell the focus, the
  /// first focusable node below it: a control that tells its focus on a
  /// node of its own under its `Focus` (Flutter's `Slider`). Read from the
  /// render tree, not by a finder over the whole element tree at each stop.
  static SemanticsNode? nodeOfFocus(FocusNode focus) {
    final object = focus.context?.findRenderObject();
    if (object == null) return null;
    RenderObject? up = object;
    var above = up.debugSemantics;
    while (up != null && (above == null || above.isMergedIntoParent)) {
      up = up.parent;
      above = up?.debugSemantics;
    }
    if (above != null && _focusable(above.getSemanticsData())) return above;
    SemanticsNode? below;
    void visit(RenderObject child) {
      if (below != null) return;
      final node = child.debugSemantics;
      if (node != null &&
          !node.isMergedIntoParent &&
          _focusable(node.getSemanticsData())) {
        below = node;
        return;
      }
      child.visitChildren(visit);
    }

    object.visitChildren(visit);
    return below ?? above;
  }

  /// Whether the browser's focus is on [ancestor]'s element or on one
  /// inside it.
  bool domFocusIn(int ancestor) {
    final focus = domFocus;
    if (focus == null) return false;
    SemanticsNode? node = _all().where((n) => n.id == focus).firstOrNull;
    while (node != null) {
      if (node.id == ancestor) return true;
      node = node.parent;
    }
    return false;
  }

  /// The route node the browser's focus is in, the innermost; `null`: none
  /// (the body, or a node of no route).
  int? get domFocusRoute {
    final focus = domFocus;
    if (focus == null) return null;
    SemanticsNode? node = _all().where((n) => n.id == focus).firstOrNull;
    while (node != null) {
      if (node.getSemanticsData().flagsCollection.scopesRoute) return node.id;
      node = node.parent;
    }
    return null;
  }

  /// What a screen reader would say of the element with the browser's
  /// focus: its label, else its tooltip; `null` for the body.
  String? get domFocusLabel {
    final focus = domFocus;
    if (focus == null) return null;
    final node = _all().where((n) => n.id == focus).firstOrNull;
    if (node == null) return null;
    final data = node.getSemanticsData();
    return data.label.isNotEmpty ? data.label : data.tooltip;
  }

  /// A click on [finder]: focus, then tap, as the browser sends them — the
  /// focus on the press, the tap on the release, a frame or more later.
  Future<void> click(Finder finder) async {
    final node = tester.getSemantics(finder);
    if (_clickFocuses(node.getSemanticsData())) {
      domFocus = node.id;
      _owner.performAction(node.id, SemanticsAction.focus);
      await tester.pump(frame);
      follow();
    }
    _owner.performAction(node.id, SemanticsAction.tap);
    await settle();
  }

  /// A screen reader's click on [finder]: VoiceOver and NVDA activate an
  /// element with a DOM `click` — no press, so the browser's focus stays
  /// where it was, and the engine sends the tap alone.
  Future<void> domClick(Finder finder) async {
    _owner.performAction(tester.getSemantics(finder).id, SemanticsAction.tap);
    await settle();
  }

  /// A right-click on [finder]: the press focuses its element as a click's
  /// does; the release is a secondary tap, which the engine sends on as
  /// pointer events — no semantics action — to the framework's gesture
  /// detectors (a menu's trigger).
  Future<void> rightClick(Finder finder) async {
    final node = tester.getSemantics(finder);
    if (_clickFocuses(node.getSemanticsData())) {
      domFocus = node.id;
      _owner.performAction(node.id, SemanticsAction.focus);
      await tester.pump(frame);
      follow();
    }
    await tester.tapAt(
      tester.getCenter(finder),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle();
  }

  /// A frame of a browser.
  static const frame = Duration(milliseconds: 16);

  /// A key the browser sends to the page — the framework hears it wherever
  /// the browser's focus is (the engine listens on the window).
  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle();
  }

  /// Pumps [frames] frames of [step], and follows each the way the browser
  /// and the web engine do.
  Future<void> settle({
    int frames = 12,
    Duration step = const Duration(milliseconds: 100),
  }) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(step);
      follow();
      await tester.pump();
      follow();
    }
  }

  /// Every step the model took, for a test that fails.
  final List<String> trace = [];

  /// What the browser and the engine do after a frame.
  void follow() {
    if (_lossPending) {
      _lossPending = false;
      trace.add('the view is told it lost the focus');
      _viewLost();
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    trace.add(
      'dom=$domFocus view=$viewFocused primary='
      '${primary?.debugLabel ?? primary}',
    );
    // The framework asked for the view's focus while the view had none — a
    // node took it: the engine focuses the view (nothing inside it has the
    // focus), and says so.
    if (!viewFocused &&
        pageHasFocus &&
        primary != null &&
        primary != FocusManager.instance.rootScope) {
      trace.add('the view is focused again');
      _viewFocused();
      return;
    }
    final nodes = _all().toList();
    final present = {for (final node in nodes) node.id};
    final parents = {for (final node in nodes) node.id: node.parent?.id};

    // The update removes the elements of the nodes that left the tree
    // first. The one with the browser's focus leaves the page's body with
    // it; the engine forgets the others' last word.
    var lost = false;
    final had = domFocus;
    if (had != null && !present.contains(had)) {
      trace.add('element $had went');
      domFocus = null;
      lost = viewFocused && pageHasFocus;
    } else if (had != null && _moved(had, parents)) {
      // Then it moves the elements whose node has a new parent — with them
      // whatever is inside. The browser blurs the element with its focus
      // when it moves; a text field is focused again, all of it selected.
      final data = nodes.firstWhere((n) => n.id == had).getSemanticsData();
      if (data.flagsCollection.isTextField) {
        trace.add('text field $had moved: focused again, its text selected');
        caretsLost.add(had);
      } else {
        trace.add('element $had moved: the browser blurred it');
        movedFocus.add(had);
        domFocus = null;
        lost = viewFocused && pageHasFocus;
      }
    }
    _parents = parents;
    _told.removeWhere((id, _) => !present.contains(id));

    // Each focusable node's element hears whether it is focused — when
    // that changed since the last word.
    int? asked;
    for (final node in nodes) {
      final data = node.getSemanticsData();
      if (!_focusable(data)) {
        _told.remove(node.id);
        continue;
      }
      final focused = _focused(data);
      if (_told[node.id] == focused) continue;
      _told[node.id] = focused;
      if (focused) asked = node.id;
    }

    // A route node that appeared, when no node asked: its default focus.
    int? byDefault;
    for (final node in nodes) {
      if (!isRoute(node)) continue;
      if (!_routes.add(node.id)) continue;
      if (asked != null || byDefault != null) continue;
      byDefault = _routeDefault(node);
      if (byDefault != null) {
        trace.add('route ${node.id}: $byDefault by default');
      }
    }
    _routes.retainWhere(present.contains);

    if (lost) {
      switch (lossTold) {
        case LossTold.atOnce:
          _viewLost();
        case LossTold.aTurnLater:
          _lossPending = true;
        case LossTold.never:
          trace.add('the loss goes untold');
      }
    }

    // After the update: the element asked for — or the route's default —
    // gets the browser's focus; coming into a view that had none, the view
    // is focused.
    final target = asked ?? byDefault;
    if (target != null && target != domFocus) {
      trace.add('element $target focused');
      domFocus = target;
      if (!viewFocused && pageHasFocus) _viewFocused();
    }
  }

  /// Whether the element of [id], or one it is in, has another parent in
  /// [parents] than after the last update.
  bool _moved(int id, Map<int, int?> parents) {
    for (int? node = id; node != null; node = parents[node]) {
      if (_parents.containsKey(node) && _parents[node] != parents[node]) {
        return true;
      }
    }
    return false;
  }

  /// The first node under [route], depth first in traversal order, that
  /// takes a route's default focus: focusable, or a leaf with a label.
  int? _routeDefault(SemanticsNode route) {
    int? found;
    bool visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (_focusable(data) ||
          (_inOrder(node).isEmpty && data.label.trim().isNotEmpty)) {
        found = node.id;
        return false;
      }
      for (final child in _inOrder(node)) {
        if (!visit(child)) return false;
      }
      return true;
    }

    for (final child in _inOrder(route)) {
      if (!visit(child)) break;
    }
    return found;
  }

  static Iterable<SemanticsNode> _inOrder(SemanticsNode node) => node
      .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
      .where((child) => !child.isMergedIntoParent);

  void _viewLost() {
    viewFocused = false;
    tester.binding.handleViewFocusChanged(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.unfocused,
        direction: ViewFocusDirection.undefined,
      ),
    );
  }

  void _viewFocused() {
    viewFocused = true;
    tester.binding.handleViewFocusChanged(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.focused,
        direction: ViewFocusDirection.forward,
      ),
    );
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void dispose() {
    AppPageFocus.debugHas = null;
    AppRouteFocusTrap.debugWeb = false;
    _handle.dispose();
  }
}
