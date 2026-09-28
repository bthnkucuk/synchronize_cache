import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// A route over a page — a sheet, a dialog, a palette — that gives the
/// keyboard's focus back to where it was when the route opened, once the
/// route is gone.
///
/// Flutter hands the focus back to the page beneath by itself, as long as
/// nothing takes it on the way. On the web something does: the element with
/// the browser's focus is one of the route's own — the × that was clicked, a
/// field — and it is removed with the route. The page then has no focus in
/// the browser, and Flutter parks its own on the root scope, where no
/// shortcut hears a key: ⌘K and the demo's Alt+W did nothing until the
/// reader clicked the page (QA 2026-09-28 #3).
///
/// So when the route is disposed and the focus is lost — on no node, parked
/// on the root scope, or on a bare scope around the node that had it — that
/// node gets it back: the button that opened the route when it was reached
/// by the keyboard, or wherever the focus was; when that node is gone or
/// hidden, the navigator's own scope, which passes it on to the page it
/// shows. Getting the focus makes the view ask the browser for the focus
/// again; when the browser gives it, Flutter hands it to the first focusable
/// node of the page ([View]), and the node that should have it takes it
/// back once more.
///
/// A focus that is somewhere real — the reader clicked a field while the
/// route was on its way out, another route opened — is left where it is.
mixin AppFocusReturn<T> on ModalRoute<T> {
  FocusNode? _returnTo;
  FocusNode? _fallback;

  @override
  void install() {
    // Before this route's own scope takes the focus.
    _returnTo = FocusManager.instance.primaryFocus;
    _fallback = navigator?.focusNode;
    super.install();
  }

  @override
  void dispose() {
    final target = _usable(_returnTo) ? _returnTo : _fallback;
    _returnTo = null;
    _fallback = null;
    if (_usable(target) && _lost(around: target!)) _FocusReturn(target).run();
    super.dispose();
  }
}

/// Whether [node] is in the tree and can have the focus now: not disposed,
/// not detached, not in a part of the page that is hidden.
bool _usable(FocusNode? node) =>
    node != null &&
    node.parent != null &&
    (node.context?.mounted ?? false) &&
    node.canRequestFocus;

/// Whether the focus is nowhere a key can be handled on the way to [around].
bool _lost({required FocusNode around}) {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus == FocusManager.instance.rootScope) return true;
  return focus is FocusScopeNode &&
      (focus == around || around.ancestors.contains(focus));
}

/// Gives [_node] the focus, and gives it back once more when the view,
/// getting the browser's focus again because of it, hands the focus to the
/// first node of the page — for the rest of this frame and the next.
final class _FocusReturn with WidgetsBindingObserver {
  new(this._node);

  final FocusNode _node;
  var _framesLeft = 2;

  void run() {
    WidgetsBinding.instance.addObserver(this);
    _node.requestFocus();
    SchedulerBinding.instance
      ..addPostFrameCallback(_countFrame)
      ..ensureVisualUpdate();
  }

  void _countFrame(Duration _) {
    if (--_framesLeft > 0) {
      SchedulerBinding.instance
        ..addPostFrameCallback(_countFrame)
        ..ensureVisualUpdate();
      return;
    }
    _stop();
  }

  void _stop() => WidgetsBinding.instance.removeObserver(this);

  /// Called after the view's own handler, which asked for the first node of
  /// the page: this request is the later one, and the one that counts.
  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state != ViewFocusState.focused) return;
    _stop();
    if (_usable(_node)) _node.requestFocus();
  }
}
