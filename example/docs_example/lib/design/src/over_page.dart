import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// A route over a page — a sheet, a dialog, a palette — followed from the
/// moment it is on screen until it is gone, its closing included: what a
/// toast waits for.
///
/// DESIGN.md, "Transient states": a toast never comes while a sheet, a
/// dialog or a palette is still closing. A sheet that saves, a dialog that
/// confirms, closes first; the result's toast comes once it is gone — the
/// two never move at once, and a toast of the demo's window, which lies
/// under the routes over the page, is never drawn under one on its way
/// out.
mixin AppOverPage<T> on ModalRoute<T> {
  static final _onScreen = <ModalRoute<Object?>>{};
  static final _closing = <ModalRoute<Object?>>{};
  static final _waiting = <VoidCallback>[];
  static bool _looking = false;

  /// Whether a route over a page is on its way out now.
  static bool get closing => _closing.isNotEmpty;

  /// Runs [show] once no route over a page is on its way out: at once when
  /// none is on screen. With one on screen it looks again after the frame —
  /// a route whose page the router has just taken away starts to close in
  /// that frame — and, while one closes, once the last one is gone. What
  /// waits runs in the order it came.
  static void whenNoneCloses(VoidCallback show) {
    if (_onScreen.isEmpty && _waiting.isEmpty) {
      show();
      return;
    }
    _waiting.add(show);
    _lookAfterFrame();
  }

  static void _lookAfterFrame() {
    if (_looking) return;
    _looking = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _looking = false;
        _release();
      })
      ..ensureVisualUpdate();
  }

  static void _release() {
    if (_closing.isNotEmpty || _waiting.isEmpty) return;
    final ready = List.of(_waiting);
    _waiting.clear();
    for (final show in ready) {
      show();
    }
  }

  @override
  void install() {
    super.install();
    _onScreen.add(this);
  }

  /// How open a closing route may still be, and be gone: the last hundredth
  /// of a sheet's spring is not seen, and takes a second of its own.
  static const double _seen = 0.01;

  @override
  bool didPop(T? result) {
    final popped = super.didPop(result);
    if (popped && _closing.add(this)) animation?.addListener(_whileClosing);
    return popped;
  }

  void _whileClosing() {
    if ((animation?.value ?? 0) <= _seen) _gone();
  }

  /// Out of sight: what waited for it is shown after this frame — never
  /// while the navigator is still taking the route away.
  void _gone() {
    animation?.removeListener(_whileClosing);
    if (_closing.remove(this) && _closing.isEmpty && _waiting.isNotEmpty) {
      _lookAfterFrame();
    }
  }

  @override
  void dispose() {
    _onScreen.remove(this);
    _gone();
    super.dispose();
  }
}
