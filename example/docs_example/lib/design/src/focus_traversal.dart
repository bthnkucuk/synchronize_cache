import 'dart:async';

import 'package:docs_example/design/src/lazy_traversal.dart';
import 'package:flutter/widgets.dart';

/// How the keyboard goes round the app — Tab and Shift+Tab: in reading
/// order inside each region of the frame, the regions in an order of their
/// own ([AppFocusRegion]), and every stop it lands on scrolled into view,
/// from whichever side it is on. Put it at the app's root, in
/// `MaterialApp.builder`, around everything the builder builds.
///
/// - **One policy for every group** ([policy]): the app's, the navigators'
///   — a navigator takes the policy of the group around it — and the
///   regions'. The stop a press moves to is chosen by the policy of the
///   group the focus is in, and scrolled to by that policy's
///   `requestFocusCallback`: a group with Flutter's default policy would
///   scroll its stops the default way.
/// - **A stop is scrolled to from whichever side it is on.** Flutter
///   scrolls a stop into view at the end of its scroll view going forward
///   and at the start going back, and each of those does nothing for a stop
///   on the other side: Shift+Tab from the top of an article focused its
///   footer's buttons far below, and Tab a "Copy" far above — presses after
///   which nothing on screen had the focus (QA round 7, N47, N49).
/// - **A lazily built scroll view has all its stops** ([AppLazyTraversal]):
///   the policy asks it before focusing one of its stops, or leaving it.
/// - **What is not laid out on screen is no stop.** A list keeps an item
///   it scrolled away from alive, off stage and unpainted, while the item
///   asks it to — a button's ink does, as its focus highlight fades — and
///   Flutter's traversal still counted its stop, at no place on the page
///   (its rect is not a number): the next Tab went back to it.
/// - **A press with nowhere else to go is still the app's.** In a loop with
///   one stop — a sheet with its "Close" — Tab moves nothing, and Flutter
///   says the key was not handled: a browser then does its own Tab, out of
///   the sheet and onto the page's elements under it (QA round 7, N51).
///   The policy keeps the key wherever the walk goes round.
/// - **Tab goes round the app** — a closed loop, a scope of its own around
///   what the builder builds, whose policy is [policy]. The routes of the
///   root navigator hand their edge on to the scope around them, and before
///   this one that was the view's, which scrolls with Flutter's default
///   policy: Shift+Tab from the masthead's first stop focused the outline's
///   last entry below the fold without scrolling to it. On the web Tab never
///   leaves the Flutter view for the browser's own controls; it did not
///   before either (the view's scope went round too).
class AppFocusTraversal extends StatefulWidget {
  const new({super.key, required this.child});

  final Widget child;

  /// The app's traversal policy: the order of [AppFocusRegion]s among
  /// their siblings, reading order inside each and wherever no region is
  /// said — every group of the app uses it.
  static final FocusTraversalPolicy policy = _AppTraversalPolicy();

  /// Where Flutter's traversal moves the focus: to [node], unless a lazily
  /// built scroll view has a stop on the way that is not built yet
  /// ([AppLazyTraversal]), which then takes the press over.
  static void _moveTo(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    // Flutter scrolls a stop Tab moves to into view at the end, and one
    // Shift+Tab moves to at the start: that is the press's direction.
    final forward =
        alignmentPolicy != ScrollPositionAlignmentPolicy.keepVisibleAtStart;
    if (AppLazyTraversal.takesOver(node, forward: forward)) return;
    reveal(node);
  }

  /// Focuses [node] and scrolls it into view from whichever side it is on,
  /// in every scroll view it is in: to the end of a view it is below, to
  /// the start of one it is above; one taller than the view shows its
  /// start. Nothing moves for a stop that is in view.
  static void reveal(FocusNode node) {
    node.requestFocus();
    final context = node.context;
    if (context == null || !context.mounted) return;
    unawaited(
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
    unawaited(
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ),
    );
  }

  @override
  State<AppFocusTraversal> createState() => _AppFocusTraversalState();
}

/// [AppFocusTraversal.policy]: the regions' order, then reading order, over
/// the stops that are laid out on screen — and the one the walk is at, and
/// the groups it is in, wherever they are.
final class _AppTraversalPolicy extends OrderedTraversalPolicy {
  new()
    : super(
        secondary: ReadingOrderTraversalPolicy(
          requestFocusCallback: AppFocusTraversal._moveTo,
        ),
        requestFocusCallback: AppFocusTraversal._moveTo,
      );

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) => super.sortDescendants([
    for (final node in descendants)
      if (node == currentNode ||
          currentNode.ancestors.contains(node) ||
          node.rect.isFinite)
        node,
  ], currentNode);

  // A press with nowhere else to go keeps the key: a sheet whose one stop
  // has the focus. Flutter says such a press did nothing, and a browser
  // then takes the key itself — its own Tab walked the page's elements
  // under the sheet, the masthead and the rail, where Esc no longer closed
  // it (QA round 7, N51).
  @override
  bool next(FocusNode currentNode) =>
      super.next(currentNode) || _goesRound(currentNode);

  @override
  bool previous(FocusNode currentNode) =>
      super.previous(currentNode) || _goesRound(currentNode);

  /// Whether the walk from [node] stays in the app: the scope it is in goes
  /// round, or hands its edge on to one that does.
  static bool _goesRound(FocusNode node) {
    for (
      var scope = node.nearestScope;
      scope != null;
      scope = scope.enclosingScope
    ) {
      switch (scope.traversalEdgeBehavior) {
        case TraversalEdgeBehavior.closedLoop:
          return true;
        case TraversalEdgeBehavior.parentScope:
          continue;
        case TraversalEdgeBehavior.leaveFlutterView ||
            TraversalEdgeBehavior.stop:
          return false;
      }
    }
    return false;
  }
}

class _AppFocusTraversalState extends State<AppFocusTraversal> {
  final _scope = FocusScopeNode(
    debugLabel: 'AppFocusTraversal',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  // The group around the scope: the scope's own traversal — its edge, the
  // way into it — takes the policy of the group around it.
  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: AppFocusTraversal.policy,
    child: FocusScope(
      node: _scope,
      includeSemantics: false,
      child: widget.child,
    ),
  );
}

/// The regions of the site's frame, in the order the keyboard visits them:
/// the masthead, the rail, the section — in a docs page the sidebar, the
/// page and the outline — and a phone's bottom bar. Only the order among
/// siblings counts: the section's regions sort inside the section.
enum AppFrameRegion {
  masthead,
  rail,
  section,
  sidebar,
  page,
  outline,
  bottomBar,
}

/// A region of the frame ([AppFrameRegion]): a traversal group of its own,
/// visited whole, in its place among the regions around it — whatever is
/// scrolled where. Reading order inside it.
///
/// The frame was one group in reading order, sorted again at every press
/// from where things were at that moment: a list that scrolled under the
/// focus reordered the walk. At 900 px of height the sidebar's pages below
/// the fold came after the outline's, and once one was focused and scrolled
/// into view it sorted before the page — Tab fell into the page and started
/// over, and never reached the masthead, the rail or the rest of the
/// sidebar (QA round 7, N48).
class AppFocusRegion extends StatelessWidget {
  const new({super.key, required this.region, required this.child});

  final AppFrameRegion region;
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusTraversalOrder(
    order: NumericFocusOrder(region.index.toDouble()),
    child: FocusTraversalGroup(policy: AppFocusTraversal.policy, child: child),
  );
}
