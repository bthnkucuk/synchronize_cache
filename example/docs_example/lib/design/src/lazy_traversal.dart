import 'dart:math' as math;

import 'package:docs_example/design/src/focus_traversal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// A vertical scroll view whose content is built as it comes into view — a
/// docs page — and whose Tab stops the keyboard reaches all, in order:
/// Tab and Shift+Tab never pass over a stop that is not built yet.
///
/// Flutter's traversal knows the stops that are built: those on screen and
/// in the cache extent around it (250 px). A docs page's stops — a heading's
/// "Link to this section", a code block's "Copy" — are often further apart
/// than that, and the page's head and footer are always built: after the
/// last stop built, Tab went on to the footer, half a page away, and
/// Shift+Tab from there came back to the few stops at the top — 8 of
/// quick-start's 43 (QA round 7, N50).
///
/// So when a press of the app's traversal ([AppFocusTraversal]) would pass
/// over content that is not built — to a stop beyond it, out of the view
/// with more of it below, or into the view from outside while it is
/// scrolled away from the end the press comes in at — the view takes the
/// press over: it builds further, a frame at a time, until the next stop in
/// the press's direction is built, focuses that stop and scrolls it into
/// view; the frame after, it builds as little as before. A press made
/// while it looks is made again once the stop is found.
///
/// It builds further by its cache extent ([builder]), not by scrolling: the
/// stop the walk comes from stays built, and with it the element that has
/// the browser's focus, until the next stop has the focus. An element
/// removed with the focus on it loses the page its focus, and the view
/// hands it to its first node. Coming in from outside — nothing in the view
/// has the focus — it scrolls to the view's start (Tab) or end (Shift+Tab)
/// first, and looks from there: the way into a page is its first stop.
///
/// The view is a traversal group of its own: among what is around it, its
/// stops go as one, in the view's place — not each where it is scrolled to,
/// a stop far below the fold after the button under the view.
class AppLazyTraversal extends StatefulWidget {
  const new({super.key, required this.controller, required this.builder});

  /// The scroll view's controller.
  final ScrollController controller;

  /// The scroll view, built with `cacheExtent` as its `scrollCacheExtent`:
  /// `null`, the default, while no stop is looked for.
  final Widget Function(BuildContext context, ScrollCacheExtent? cacheExtent)
  builder;

  /// Whether a view takes over the press that moves the focus to [to] —
  /// [forward] for Tab: the view [to] is in, or the one the focus is
  /// leaving, when the press would pass over a stop of it that is not
  /// built. The app's traversal asks before it focuses a stop.
  static bool takesOver(FocusNode to, {required bool forward}) {
    final from = FocusManager.instance.primaryFocus;
    final view = _of(to) ?? _of(from);
    return view != null && view._takesOver(from, to, forward: forward);
  }

  static _AppLazyTraversalState? _of(FocusNode? node) {
    final context = node?.context;
    if (context == null || !context.mounted) return null;
    return context.getInheritedWidgetOfExactType<_LazyTraversalScope>()?.state;
  }

  @override
  State<AppLazyTraversal> createState() => _AppLazyTraversalState();
}

class _AppLazyTraversalState extends State<AppLazyTraversal> {
  /// The node every stop of the view is under.
  final _stops = FocusNode(
    debugLabel: 'AppLazyTraversal',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// The cache extent the view is built with; `null`: the default.
  double? _cacheExtent;

  /// The stop being looked for; `null` while none is.
  _Search? _search;

  /// The presses made while a stop was looked for — `true` for Tab — to be
  /// made again, in order, once it is found.
  final List<bool> _pending = [];

  @override
  void dispose() {
    _search = null;
    _stops.dispose();
    super.dispose();
  }

  bool _contains(FocusNode? node) =>
      node != null && node.ancestors.contains(_stops);

  /// The view along its content, now; `null` while it is not laid out.
  _Span? _span() {
    final controller = widget.controller;
    if (!controller.hasClients) return null;
    final position = controller.position;
    if (position.axisDirection != AxisDirection.down ||
        !position.hasPixels ||
        !position.hasContentDimensions ||
        !position.hasViewportDimension) {
      return null;
    }
    final box = position.context.notificationContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return _Span(
      top: box.localToGlobal(Offset.zero).dy,
      pixels: position.pixels,
      viewport: position.viewportDimension,
      cache: _cacheExtent ?? RenderAbstractViewport.defaultCacheExtent,
      start: position.minScrollExtent,
      end: position.maxScrollExtent + position.viewportDimension,
    );
  }

  bool _takesOver(FocusNode? from, FocusNode to, {required bool forward}) {
    if (_search != null) {
      _pending.add(forward);
      return true;
    }
    final span = _span();
    if (span == null) return false;
    final inFrom = _contains(from);
    final inTo = _contains(to);
    if (!inFrom && !inTo) return false;
    // A stop the reader scrolled away from, kept alive off stage, is at no
    // place to look on from.
    if (inFrom && !from!.rect.isFinite) return false;
    // Where the walk comes from — outside, before the view's start or after
    // its end — and where Flutter's order would take it.
    final origin = inFrom ? span.at(from!) : _Span.outside(forward: forward);
    final Rect? target = inTo ? span.rectOf(to) : null;
    final passesOver = forward
        ? (origin.$1 < span.builtTop && !span.builtFromStart) ||
              ((target == null || target.top > span.builtBottom) &&
                  !span.builtToEnd)
        : (origin.$1 > span.builtBottom && !span.builtToEnd) ||
              ((target == null || target.bottom < span.builtTop) &&
                  !span.builtFromStart);
    if (!passesOver) return false;
    _search = _Search(
      from: from,
      origin: origin,
      forward: forward,
      fallback: inTo ? null : to,
    );
    if (span.builds(origin.$1)) {
      _buildFurther(span);
    } else {
      // Nothing where the walk comes from has an element to lose: the view
      // goes there, and looks on from it.
      widget.controller.position.jumpTo(
        (forward ? origin.$1 : origin.$1 - span.viewport).clamp(
          span.start,
          span.end - span.viewport,
        ),
      );
    }
    _afterFrame(_look);
    return true;
  }

  /// One frame of the search: the next stop in the press's direction, if
  /// what lies between it and the walk is built; else build further.
  void _look() {
    final search = _search;
    if (search == null || !mounted) return;
    final span = _span();
    if (span == null || !search.stillFrom(_stops)) {
      _finish();
      return;
    }
    final next = _nextStop(span, search);
    final nextRect = next == null ? null : span.rectOf(next);
    final reached =
        nextRect != null &&
        (search.forward
            ? nextRect.top <= span.builtBottom
            : nextRect.bottom >= span.builtTop);
    final allBuilt = search.forward ? span.builtToEnd : span.builtFromStart;
    if (reached || allBuilt) {
      _land(next ?? search.fallback);
      return;
    }
    _buildFurther(span);
    _afterFrame(_look);
  }

  /// The built stop nearest after the search's origin — before it, going
  /// back — in the order of the view's content: top, then left.
  FocusNode? _nextStop(_Span span, _Search search) {
    FocusNode? best;
    (double, double)? bestAt;
    for (final node in _stops.traversalDescendants) {
      // A stop of an item kept alive off stage is at no place on the page.
      if (!(node.context?.mounted ?? false) || !node.rect.isFinite) continue;
      final at = span.at(node);
      final order = _compare(at, search.origin);
      if (search.forward ? order <= 0 : order >= 0) continue;
      if (bestAt == null ||
          (search.forward
              ? _compare(at, bestAt) < 0
              : _compare(at, bestAt) > 0)) {
        best = node;
        bestAt = at;
      }
    }
    return best;
  }

  void _buildFurther(_Span span) =>
      setState(() => _cacheExtent = math.max(span.cache * 2, span.viewport));

  /// Focuses [stop] and scrolls it into view. The view keeps what it built
  /// for one more frame — the one that moves the browser's focus.
  void _land(FocusNode? stop) {
    if (stop != null && (stop.context?.mounted ?? false)) {
      AppFocusTraversal.reveal(stop);
    }
    _afterFrame(_finish);
  }

  void _finish() {
    _search = null;
    if (!mounted) return;
    if (_cacheExtent != null) setState(() => _cacheExtent = null);
    if (_pending.isNotEmpty) _afterFrame(_replay);
  }

  /// Makes the first press made while the stop was looked for again.
  void _replay() {
    if (!mounted || _search != null || _pending.isEmpty) return;
    final forward = _pending.removeAt(0);
    // The root scope, where a lost focus is parked, has no context to walk
    // from.
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.context != null) {
      if (forward) {
        focus.nextFocus();
      } else {
        focus.previousFocus();
      }
    }
    if (_search == null && _pending.isNotEmpty) _afterFrame(_replay);
  }

  void _afterFrame(VoidCallback callback) => SchedulerBinding.instance
    ..addPostFrameCallback((_) => callback())
    ..ensureVisualUpdate();

  @override
  Widget build(BuildContext context) => _LazyTraversalScope(
    state: this,
    child: FocusTraversalGroup(
      policy: AppFocusTraversal.policy,
      child: Focus(
        focusNode: _stops,
        includeSemantics: false,
        child: widget.builder(context, switch (_cacheExtent) {
          final pixels? => ScrollCacheExtent.pixels(pixels),
          null => null,
        }),
      ),
    ),
  );
}

/// A stop being looked for.
final class _Search {
  new({
    required this.from,
    required this.origin,
    required this.forward,
    required this.fallback,
  });

  /// Where the focus was when the press was made.
  final FocusNode? from;

  /// Where the walk is along the view's content: the stop's top and left.
  final (double, double) origin;

  /// Whether the press was Tab.
  final bool forward;

  /// Where Flutter's order took the walk out of the view — focused when no
  /// stop is found before it.
  final FocusNode? fallback;

  /// Whether the focus is still where the press left it: on [from], or on
  /// a scope around the view (the focus leaving the page is handed to the
  /// page's scope first). A focus the reader took elsewhere ends the
  /// search.
  bool stillFrom(FocusNode stops) {
    final focus = FocusManager.instance.primaryFocus;
    return focus == from ||
        (focus is FocusScopeNode && stops.ancestors.contains(focus));
  }
}

/// A vertical scroll view along its content — `0` at its start — now.
final class _Span {
  new({
    required this.top,
    required this.pixels,
    required this.viewport,
    required this.cache,
    required this.start,
    required this.end,
  });

  /// Where outside the view a walk comes in from: before its start (Tab),
  /// after its end.
  static (double, double) outside({required bool forward}) =>
      forward ? (double.negativeInfinity, 0) : (double.infinity, 0);

  /// The global y of the viewport's top.
  final double top;
  final double pixels;
  final double viewport;
  final double cache;
  final double start;
  final double end;

  /// What is built: the viewport and the cache on either side of it.
  double get builtTop => pixels - cache;
  double get builtBottom => pixels + viewport + cache;
  bool get builtFromStart => builtTop <= start;
  bool get builtToEnd => builtBottom >= end;
  bool builds(double y) => y >= builtTop && y <= builtBottom;

  /// [node]'s rect along the content.
  Rect rectOf(FocusNode node) => node.rect.translate(0, pixels - top);

  /// Where [node] is along the content: its top, then its left.
  (double, double) at(FocusNode node) {
    final rect = rectOf(node);
    return (rect.top, rect.left);
  }
}

int _compare((double, double) a, (double, double) b) =>
    a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);

class _LazyTraversalScope extends InheritedWidget {
  const new({required this.state, required super.child});

  final _AppLazyTraversalState state;

  @override
  bool updateShouldNotify(_LazyTraversalScope oldWidget) => false;
}
