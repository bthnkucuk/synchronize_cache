import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Keeps the keyboard in a route over a page — a sheet, a dialog, the
/// palette — while it is the one on top: the design's focus contract (QA
/// 2026-09-28 UI-2, F6, F22).
///
/// - **Opened, the focus is in it.** Pushed by a tap, or there when its
///   navigator was built — a link, a refresh — the route takes the focus
///   once its first frame is laid out, unless something in it took it
///   already (a field that autofocuses): Esc closes it and the keys reach
///   it at once. A route that arrived with the page used to leave the
///   focus on the page under the barrier, where Esc did nothing and Tab
///   walked the window beneath.
/// - **Tab and Shift+Tab go round inside it**: its content sits in a focus
///   scope of its own, a closed loop — also on the web, where a route
///   otherwise lets the focus leave the Flutter view at its last control,
///   and the browser then walks the page's other elements under the
///   barrier.
/// - **What is beneath does not take it back.** Flutter hands a navigator's
///   page the focus a moment after it is built (an autofocus under the
///   route), which pulled the focus under the barrier; the route takes it
///   back. Focus outside the route's navigator — the site's masthead, the
///   palette over everything, the browser's own — is left alone after the
///   opening, and so is the focus while the route is on its way out.
///
/// Where the focus goes once the route is gone is [AppFocusReturn]'s.
class AppRouteFocusTrap extends StatefulWidget {
  const new({
    super.key,
    required this.route,
    required this.child,
    this.debugLabel,
  });

  /// The route whose content [child] is.
  final ModalRoute<Object?> route;
  final Widget child;
  final String? debugLabel;

  @override
  State<AppRouteFocusTrap> createState() => _AppRouteFocusTrapState();
}

class _AppRouteFocusTrapState extends State<AppRouteFocusTrap> {
  late final FocusScopeNode _scope = FocusScopeNode(
    debugLabel: widget.debugLabel ?? 'AppRouteFocusTrap',
    // The default of a scope, and said so: Tab never leaves the route.
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );

  /// Whether the route has taken the focus since it opened.
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
    SchedulerBinding.instance.addPostFrameCallback((_) => _open());
  }

  bool get _onTop {
    final route = widget.route;
    if (!mounted || !route.isCurrent || !route.isActive) return false;
    final status = route.animation?.status;
    return status != AnimationStatus.reverse &&
        status != AnimationStatus.dismissed;
  }

  bool get _hasFocus {
    final focus = FocusManager.instance.primaryFocus;
    return focus != null &&
        (focus == _scope || focus.ancestors.contains(_scope));
  }

  /// The route's first frame: the focus comes in, wherever it was — the
  /// page under it, a navigation outside its navigator, nowhere.
  ///
  /// Under another route from the start — a sheet a link brought with a
  /// dialog over it — it takes nothing now: when that one closes, Flutter
  /// hands the focus to this route, and [_keepFocus] brings it into the
  /// scope.
  void _open() {
    if (_opened || !mounted) return;
    _opened = true;
    if (_onTop && !_hasFocus) _scope.requestFocus();
  }

  /// The focus went beneath the route, in its own navigator — the page it
  /// covers took it, or the route's own scope around this one: it comes
  /// back.
  void _keepFocus() {
    if (!_opened || !_onTop || _hasFocus) return;
    final focus = FocusManager.instance.primaryFocus;
    final beneath = widget.route.navigator?.focusNode;
    if (focus == null || beneath == null) return;
    if (focus == beneath || focus.ancestors.contains(beneath)) {
      _scope.requestFocus();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}
