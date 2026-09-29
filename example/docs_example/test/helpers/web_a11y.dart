import 'dart:ui';

import 'package:docs_example/design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a browser does with the app when its accessibility tree is on —
/// the part of it the focus contract meets (QA round 3's N13, N18, N19,
/// where the app's own tests, with the tree off, saw nothing wrong).
///
/// With the tree on, every node of the semantics tree is an element of the
/// page (`<flt-semantics>`), and the browser's focus is on one of them:
///
/// - **a click** focuses the element under the pointer first — a node that
///   can be focused sends `SemanticsAction.focus`, and the framework moves
///   its focus there — then clicks it: `SemanticsAction.tap` ([click]);
/// - the browser's focus **follows the framework's** to a node the
///   framework marks focused; a focus scope, which is no node, moves
///   nothing: the element that had it keeps it;
/// - a **route that opens** with no node marked focused gets its first
///   focusable node focused by the web engine (`SemanticRouteBase`), which
///   does not tell the framework;
/// - when **the element with the focus goes** — its node left the tree, a
///   route covered it or closed — the browser puts the focus on the page's
///   body: the Flutter view has lost it (`ViewFocusEvent`, unfocused), and
///   the framework parks its focus on the root scope, where no key is heard;
/// - when the framework **asks for the view's focus** again (a node took
///   it while the view had none), the engine focuses the view and says so
///   (`ViewFocusEvent`, focused, forward), and the framework's `View` hands
///   the focus to the first node of the page.
///
/// [settle] pumps and then does all of that after every frame.
final class WebA11y {
  new(this.tester) : _handle = tester.ensureSemantics() {
    AppPageFocus.debugHas = () => pageHasFocus;
  }

  final WidgetTester tester;
  final SemanticsHandle _handle;

  /// Whether the page's document keeps the browser's focus — what a click
  /// on an element does, as opposed to a click in the address bar.
  bool pageHasFocus = true;

  /// The node whose element has the browser's focus, if one does.
  int? domFocus;

  /// Whether the Flutter view has the browser's focus.
  bool viewFocused = true;

  /// Whether the browser tells the view it lost the focus a turn after the
  /// element went, rather than in the same one — the order a browser's
  /// `focusout` task may take.
  bool lossToldLater = false;

  bool _lossPending = false;

  final Set<int> _routes = {};

  SemanticsOwner get _owner =>
      tester.binding.renderViews.first.owner!.semanticsOwner!;

  static bool _focusable(SemanticsData data) =>
      data.flagsCollection.isFocused != Tristate.none &&
      data.hasAction(SemanticsAction.focus);

  static bool _focused(SemanticsData data) =>
      data.flagsCollection.isFocused == Tristate.isTrue;

  SemanticsNode? _node(int id) {
    SemanticsNode? found;
    bool visit(SemanticsNode node) {
      if (node.id == id) {
        found = node;
        return false;
      }
      node.visitChildren(visit);
      return found == null;
    }

    final root = _owner.rootSemanticsNode;
    if (root != null) visit(root);
    return found;
  }

  Iterable<SemanticsNode> _all() sync* {
    final root = _owner.rootSemanticsNode;
    if (root == null) return;
    final stack = [root];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      yield node;
      final children = <SemanticsNode>[];
      node.visitChildren((child) {
        children.add(child);
        return true;
      });
      stack.addAll(children.reversed);
    }
  }

  /// A click on [finder]: focus, then tap, as the browser sends them.
  Future<void> click(Finder finder) async {
    final node = tester.getSemantics(finder);
    if (_focusable(node.getSemanticsData())) {
      domFocus = node.id;
      _owner.performAction(node.id, SemanticsAction.focus);
      await tester.pump();
    }
    _owner.performAction(node.id, SemanticsAction.tap);
    await settle();
  }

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
      _viewLost();
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    trace.add(
      'dom=$domFocus view=$viewFocused primary='
      '${primary?.debugLabel ?? primary}',
    );
    // The framework asked for the view's focus while the view had none —
    // a node took it: the engine focuses the view, and says so.
    if (!viewFocused &&
        pageHasFocus &&
        primary != null &&
        primary != FocusManager.instance.rootScope) {
      trace.add('the view is focused again');
      viewFocused = true;
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.focused,
          direction: ViewFocusDirection.forward,
        ),
      );
      SchedulerBinding.instance.ensureVisualUpdate();
      return;
    }
    final nodes = _all().toList();
    final focused = nodes
        .where((node) => _focused(node.getSemanticsData()))
        .lastOrNull;
    // The update removes the element with the browser's focus first: the
    // page's body has it, and the view lost it.
    final had = domFocus;
    if (had != null && _node(had) == null) {
      trace.add('element $had went');
      domFocus = null;
      if (viewFocused && pageHasFocus) {
        if (lossToldLater) {
          _lossPending = true;
          return;
        }
        _viewLost();
      }
    }
    // Then, after the update, the engine focuses the element of the node
    // the framework marks focused — which brings the browser's focus into
    // the view when it had none: `focused`, forward.
    if (focused != null && focused.id != domFocus) {
      domFocus = focused.id;
      if (!viewFocused && pageHasFocus) {
        trace.add('element ${focused.id} focused: the view is focused');
        viewFocused = true;
        tester.binding.handleViewFocusChanged(
          ViewFocusEvent(
            viewId: tester.view.viewId,
            state: ViewFocusState.focused,
            direction: ViewFocusDirection.forward,
          ),
        );
      }
    }
    // A route that has just opened, with nothing marked focused: its first
    // focusable node gets the browser's focus, quietly.
    for (final node in nodes) {
      final data = node.getSemanticsData();
      if (data.flagsCollection.scopesRoute != true ||
          _routes.contains(node.id)) {
        continue;
      }
      _routes.add(node.id);
      if (focused != null) continue;
      final first = _firstFocusableUnder(node);
      if (first != null) {
        trace.add('route $first by default');
        domFocus = first;
      }
    }
    _routes.retainWhere((id) => nodes.any((node) => node.id == id));
  }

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

  int? _firstFocusableUnder(SemanticsNode route) {
    int? found;
    bool visit(SemanticsNode node) {
      if (_focusable(node.getSemanticsData())) {
        found = node.id;
        return false;
      }
      node.visitChildren(visit);
      return found == null;
    }

    route.visitChildren(visit);
    return found;
  }

  void dispose() {
    AppPageFocus.debugHas = null;
    _handle.dispose();
  }
}
