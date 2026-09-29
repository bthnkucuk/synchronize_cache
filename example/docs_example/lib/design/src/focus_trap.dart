import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:docs_example/design/src/page_focus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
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
/// - **Lost inside the page, it comes back** (QA round 3, N13, N19). With
///   the accessibility tree on, a click focuses the element under the
///   pointer; when that element goes — the page's Edit button, covered by
///   the sheet it opened — the browser puts its focus on the page's body,
///   the Flutter view loses it, and Flutter parks its own on the root
///   scope, where no key is heard: Esc did nothing, typing went nowhere.
///   While the route is on top and the page still has the browser's focus
///   ([AppPageFocus]), a focus that is nowhere comes back to the node in the
///   route that had it last, else to the route. Getting it makes the view
///   ask the browser for the focus; when the browser gives it, the view
///   hands it to the first node of the page, and the route takes it back
///   once more. A focus the reader took elsewhere — the address bar,
///   another window — stays there.
///
/// - **The browser's focus comes in too** ([asDialog], a sheet: QA round 4,
///   N31). With the accessibility tree on, the browser's focus is on an
///   element of the page, and a click on the opener leaves it there — then,
///   the opener covered, on the page's body. A dialog's route node gives it
///   to the dialog's title by itself (the web engine focuses a new route's
///   first node); a sheet's route built none, and the focus stayed on the
///   body: a screen reader was not moved into the sheet, and its first Tab
///   started from the top of the page. A route [asDialog] is a modal dialog
///   to assistive technology — its own node, around this trap, a dialog —
///   and when the route takes the focus with nothing in it chosen, that
///   node takes it: the engine then focuses the dialog's element. Tab goes
///   on from there to the route's first control; the node is no stop of
///   the keyboard's own traversal.
///
/// Where the focus goes once the route is gone is [AppFocusReturn]'s.
class AppRouteFocusTrap extends StatefulWidget {
  const new({
    super.key,
    required this.route,
    required this.child,
    this.debugLabel,
    this.asDialog = false,
  });

  /// The route whose content [child] is.
  final ModalRoute<Object?> route;
  final Widget child;
  final String? debugLabel;

  /// Whether the trap builds the route's node — a modal dialog to a screen
  /// reader, which takes the focus when the route takes it and nothing in
  /// it has it — for a route that builds none of its own (a sheet). A
  /// route that has one (a dialog) leaves it off.
  final bool asDialog;

  /// Whether a test plays a browser (`WebA11y`): a dialog's node is
  /// focusable as on the web.
  @visibleForTesting
  static bool debugWeb = false;

  @override
  State<AppRouteFocusTrap> createState() => _AppRouteFocusTrapState();
}

class _AppRouteFocusTrapState extends State<AppRouteFocusTrap>
    with WidgetsBindingObserver {
  late final FocusScopeNode _scope = FocusScopeNode(
    debugLabel: widget.debugLabel ?? 'AppRouteFocusTrap',
    // The default of a scope, and said so: Tab never leaves the route.
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );

  /// What takes the focus when the route takes it and nothing in it is
  /// chosen: the route itself — its node, when it is [asDialog] — never a
  /// stop of Tab.
  late final FocusNode _route = FocusNode(
    debugLabel: '${widget.debugLabel ?? 'AppRouteFocusTrap'} (the route)',
    skipTraversal: true,
  );

  /// Whether the route has taken the focus since it opened.
  bool _opened = false;

  /// The node in the route that had the focus last.
  FocusNode? _last;

  /// Whether the route took the focus back from nowhere, and the view has
  /// not been focused again since: the view's own handler then gives the
  /// first node of the page the focus, and the route takes it back.
  bool _tookBack = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
    WidgetsBinding.instance.addObserver(this);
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
    if (!_onTop || _hasFocus) return;
    _scope.requestFocus();
    // A control of the route that asked for the focus (an autofocus) gets
    // it with the scope's: the route's own node takes it only when none
    // did, a frame later.
    if (widget.asDialog) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted && FocusManager.instance.primaryFocus == _scope) {
            _route.requestFocus();
          }
        })
        ..ensureVisualUpdate();
    }
  }

  /// The focus went beneath the route, in its own navigator — the page it
  /// covers took it, or the route's own scope around this one — or
  /// nowhere, while the page kept the browser's focus: it comes back.
  void _keepFocus() {
    if (!_opened || !_onTop) return;
    final focus = FocusManager.instance.primaryFocus;
    if (_hasFocus) {
      if (focus != _scope) _last = focus;
      return;
    }
    if (_nowhere(focus)) {
      if (!AppPageFocus.has) return;
      _tookBack = true;
      _takeBack();
      return;
    }
    final beneath = widget.route.navigator?.focusNode;
    if (focus == null || beneath == null) return;
    if (focus == beneath || focus.ancestors.contains(beneath)) _takeBack();
  }

  /// Whether [focus] is where no key is heard on its way to the route: no
  /// node, the root scope, or a scope the route is in — the view's, the
  /// navigator's — parked on.
  bool _nowhere(FocusNode? focus) =>
      focus == null ||
      focus == FocusManager.instance.rootScope ||
      (focus is FocusScopeNode && _scope.ancestors.contains(focus));

  /// Gives the focus to the node in the route that had it last, or to the
  /// route.
  void _takeBack() {
    final last = _last;
    if (last != null &&
        last.context != null &&
        last.canRequestFocus &&
        last.ancestors.contains(_scope)) {
      last.requestFocus();
    } else if (widget.asDialog) {
      _route.requestFocus();
    } else {
      _scope.requestFocus();
    }
  }

  /// The view has the browser's focus again, and its own handler — called
  /// before this one — gave it to the first node of the page: after the
  /// route took the focus back from nowhere, it takes it once more.
  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state != ViewFocusState.focused || !_tookBack) return;
    _tookBack = false;
    if (!_opened || !_onTop) return;
    _takeBack();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    WidgetsBinding.instance.removeObserver(this);
    _route.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = FocusScope(
      node: _scope,
      child: Focus(
        focusNode: _route,
        includeSemantics: false,
        child: widget.child,
      ),
    );
    if (!widget.asDialog) return content;
    // The route's node: a modal dialog, the focus's when the route has it
    // with nothing in it chosen. Focusable in a browser only, where the
    // page's focus is an element's (a native screen reader moves its own
    // focus into a new route).
    final browser = kIsWeb || AppRouteFocusTrap.debugWeb;
    return ListenableBuilder(
      listenable: _route,
      builder: (context, child) => Semantics(
        container: true,
        role: SemanticsRole.dialog,
        scopesRoute: true,
        explicitChildNodes: true,
        focusable: browser ? true : null,
        focused: browser ? _route.hasPrimaryFocus : null,
        onFocus: browser ? _route.requestFocus : null,
        child: child,
      ),
      child: content,
    );
  }
}
