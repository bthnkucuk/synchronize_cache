import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:docs_example/design/src/page_focus.dart';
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
///
/// With the accessibility tree on, the element with the browser's focus is
/// one of the route's own even when Flutter already gave its focus back —
/// a click focuses the element under the pointer, and the route's elements
/// leave the page a frame after the route: the view then loses the focus
/// and Flutter parks it on the root scope (QA round 3, N18: after Esc on
/// the delete dialog and on `/logs/clear` the focus was the page's body).
/// So for a few frames after the route is gone, a view that loses the focus
/// while the page keeps the browser's ([AppPageFocus]) gives it back to the
/// same node.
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
    if (_usable(target)) {
      final back = _FocusReturn(target!);
      if (_lost(around: target)) {
        back.run();
      } else {
        back.watch();
      }
    }
    super.dispose();
  }
}

/// Keeps the focus on [node] through what a browser says next, as a route
/// does ([AppFocusReturn]) — for a surface that is no route: a menu, as it
/// opens on its first item and as it closes back on its trigger. At once
/// when the focus is lost; and, for the next frames, whenever the view
/// loses the browser's focus while the page keeps it — even after the view
/// had it again.
///
/// With the accessibility tree on, the elements move or go as the surface
/// comes and goes (Flutter's menus show through an `OverlayPortal`, which
/// rebuilds the tree around the page): the element with the browser's
/// focus is blurred or removed, and a browser that says so — at once, or a
/// turn later, after the focus had come back — parked Flutter's focus
/// where no key is heard (QA round 5, N35: the user menu).
void appKeepFocus(FocusNode node) {
  if (!_usable(node)) return;
  final back = _FocusReturn(node, untilQuiet: true);
  if (_lost(around: node)) {
    back.run();
  } else {
    back.watch();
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

/// Gives [_node] the focus ([run]) — or only watches ([watch]) — and, for
/// the rest of this frame and the next few, gives it back when the view
/// loses the browser's focus inside the page, or gets it again and hands it
/// to the first node of the page.
final class _FocusReturn with WidgetsBindingObserver {
  new(this._node, {bool untilQuiet = false})
    : _untilQuiet = untilQuiet,
      _frames = untilQuiet ? 8 : 4;

  final FocusNode _node;

  /// Whether it goes on watching once the view has the focus again — a
  /// loss the browser tells a turn later can come after it did.
  final bool _untilQuiet;

  /// How long it watches: the route's elements leave the page in a frame
  /// after the route, and the browser says so in the one after that.
  final int _frames;
  late var _framesLeft = _frames;
  var _watching = false;

  /// Whether it gave [_node] the focus, and the view may get the browser's
  /// focus again because of it.
  var _asked = false;

  void run() {
    _start();
    _asked = true;
    _node.requestFocus();
  }

  /// Watches only: the focus is where it belongs now.
  void watch() => _start();

  void _start() {
    if (!_watching) WidgetsBinding.instance.addObserver(this);
    _watching = true;
    _framesLeft = _frames;
    SchedulerBinding.instance
      ..addPostFrameCallback(_countFrame)
      ..ensureVisualUpdate();
  }

  void _countFrame(Duration _) {
    if (!_watching) return;
    if (--_framesLeft > 0) {
      SchedulerBinding.instance
        ..addPostFrameCallback(_countFrame)
        ..ensureVisualUpdate();
      return;
    }
    _stop();
  }

  void _stop() {
    if (!_watching) return;
    _watching = false;
    WidgetsBinding.instance.removeObserver(this);
  }

  /// Called after the view's own handler. Focused again: that handler asked
  /// for the first node of the page, and this request is the later one, the
  /// one that counts. Unfocused while the page keeps the browser's focus:
  /// the element that had it went with the route — the node takes the focus
  /// again, the view asks the browser for it, and the focused case follows.
  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    switch (event.state) {
      case ViewFocusState.focused:
        if (!_asked) return;
        if (!_untilQuiet) _stop();
        if (_usable(_node)) _node.requestFocus();
      case ViewFocusState.unfocused:
        if (!AppPageFocus.has || !_usable(_node)) return;
        _start();
        _asked = true;
        _node.requestFocus();
    }
  }
}
