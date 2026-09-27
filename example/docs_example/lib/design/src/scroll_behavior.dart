import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Scrollbars everywhere, and a mouse wheel that glides.
///
/// Scrollbars on every platform and in both directions, drawn by the
/// theme's `ScrollbarThemeData` (always visible on desktops, while scrolling
/// on phones). Material's own behavior shows them on desktops and only
/// vertically; a docs site read with a mouse needs to show that a code
/// block scrolls sideways.
///
/// A step of a mouse wheel moves a vertical scroll view in a short glide
/// ([wheelDuration], [wheelCurve]) instead of a jump, the way a browser
/// scrolls a page. Steps that come while it glides add up: the glide turns
/// towards their sum, clamped to the content. A trackpad, a horizontal
/// wheel, Shift with the wheel and a pan-zoom gesture are left to Flutter,
/// as are the steps with reduced motion on. Physics are Material's,
/// unchanged, which is what `stupid_simple_sheet` relies on for its
/// scroll-to-drag hand-off.
///
/// The app root sets it: `MaterialApp(scrollBehavior: const
/// AppScrollBehavior())`.
class AppScrollBehavior extends MaterialScrollBehavior {
  const new();

  /// How long one wheel step glides.
  static const wheelDuration = Duration(milliseconds: 200);

  /// How a wheel step glides: fast off the mark, easing into place.
  static const Curve wheelCurve = Curves.easeOutCubic;

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final scrollbar = Scrollbar(controller: details.controller, child: child);
    final controller = details.controller;
    if (controller == null) return scrollbar;
    return _WheelGlide(
      controller: controller,
      direction: details.direction,
      reducedMotion: MediaQuery.disableAnimationsOf(context),
      child: scrollbar,
    );
  }
}

/// The scroll view's wheel steps, as glides — see [AppScrollBehavior].
class _WheelGlide extends SingleChildRenderObjectWidget {
  const new({
    required this.controller,
    required this.direction,
    required this.reducedMotion,
    super.child,
  });

  final ScrollController controller;
  final AxisDirection direction;
  final bool reducedMotion;

  @override
  _RenderWheelGlide createRenderObject(BuildContext context) =>
      _RenderWheelGlide(
        controller: controller,
        direction: direction,
        reducedMotion: reducedMotion,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderWheelGlide renderObject,
  ) => renderObject
    ..controller = controller
    ..direction = direction
    ..reducedMotion = reducedMotion;
}

class _RenderWheelGlide extends RenderProxyBox {
  new({
    required this.controller,
    required this.direction,
    required this.reducedMotion,
  });

  ScrollController controller;
  AxisDirection direction;
  bool reducedMotion;

  /// Where the current glide goes; null when none runs.
  double? _target;

  // One wheel step reaches every glide around the pointer before it is
  // resolved: the outermost first, since each is in the hit test path
  // before what it wraps.
  static PointerEvent? _step;
  static final List<_RenderWheelGlide> _reached = [];

  /// In the hit test path before the scroll view it wraps: a pointer signal
  /// goes to the first handler registered with the
  /// [PointerSignalResolver], and the scroll view registers its jump in
  /// its own turn. It takes the scroll view's area, as the scroll view
  /// itself does.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    hitTestChildren(result, position: position);
    return true;
  }

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    if (event is! PointerScrollEvent || !_isWheelStep(event)) return;
    final original = event.original ?? event;
    if (!identical(original, _step)) {
      _step = original;
      _reached.clear();
      GestureBinding.instance.pointerSignalResolver.register(event, _resolve);
    }
    _reached.add(this);
  }

  /// A vertical step of a mouse wheel, without the key that turns it
  /// sideways — what glides. Everything else is Flutter's.
  static bool _isWheelStep(PointerScrollEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return false;
    if (event.scrollDelta.dx != 0 || event.scrollDelta.dy == 0) return false;
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return !keys.contains(LogicalKeyboardKey.shiftLeft) &&
        !keys.contains(LogicalKeyboardKey.shiftRight);
  }

  /// The innermost scroll view that the step moves takes it — Flutter's
  /// own rule for a wheel over nested scroll views.
  static void _resolve(PointerSignalEvent event) {
    final reached = _reached.reversed.toList();
    _reached.clear();
    _step = null;
    for (final glide in reached) {
      if (glide._glide(event as PointerScrollEvent)) return;
    }
    // Nothing here moves: the platform may scroll what the app is in.
    event.respond(allowPlatformDefault: true);
  }

  bool _glide(PointerScrollEvent event) {
    if (axisDirectionToAxis(direction) != Axis.vertical) return false;
    if (!controller.hasClients || controller.positions.length != 1) {
      return false;
    }
    final position = controller.position;
    if (!position.physics.shouldAcceptUserOffset(position)) return false;
    final delta = axisDirectionIsReversed(direction)
        ? -event.scrollDelta.dy
        : event.scrollDelta.dy;
    final from = _target ?? position.pixels;
    final target = (from + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // At the end already, and not gliding there: an outer view may move.
    if (_target == null && target == position.pixels) return false;
    if (target == _target) return true;
    if (reducedMotion) {
      position.pointerScroll(target - position.pixels);
      return true;
    }
    _target = target;
    position
        .animateTo(
          target,
          duration: AppScrollBehavior.wheelDuration,
          curve: AppScrollBehavior.wheelCurve,
        )
        .whenComplete(() {
          if (_target == target) _target = null;
        });
    return true;
  }

  @override
  void detach() {
    _reached.remove(this);
    super.detach();
  }
}
