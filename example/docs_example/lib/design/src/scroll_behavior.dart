import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Scrollbars everywhere, and a mouse wheel that glides.
///
/// Scrollbars on every platform and in both directions, drawn by the
/// theme's `ScrollbarThemeData` (always visible on desktops, while scrolling
/// on phones). Material's own behavior shows them on desktops and only
/// vertically; a docs site read with a mouse needs to show that a code
/// block scrolls sideways.
///
/// A notch of a mouse wheel moves a vertical scroll view in a short glide
/// ([wheelDuration]) instead of a jump, the way a browser scrolls a page:
/// fast off the mark, easing into place. Notches that come while it glides
/// add up: the glide turns towards their sum, clamped to the content, from
/// where the page is and at the speed it has — a wheel spun fast scrolls on
/// at a steady pace instead of stopping and starting again at every notch.
/// The pointer stays live while the page glides: a click or a hover reaches
/// what is under it.
///
/// Only what is surely a wheel's notch glides. Firefox reports a trackpad as
/// a mouse, and macOS accelerates a real wheel's steps: a step smaller than
/// a notch ([wheelNotch]), or one of a stream of steps of changing sizes,
/// lands at once, as Flutter lands it. So do a trackpad that the browser
/// recognizes, a horizontal wheel, Shift with the wheel, a pan-zoom gesture,
/// and every step with reduced motion on. Physics are Material's,
/// unchanged, which is what `stupid_simple_sheet` relies on for its
/// scroll-to-drag hand-off.
///
/// The app root sets it: `MaterialApp(scrollBehavior: const
/// AppScrollBehavior())`.
class AppScrollBehavior extends MaterialScrollBehavior {
  const new();

  /// How long a notch glides: from the notch, or from the last of the
  /// notches that came while it glided.
  static const wheelDuration = Duration(milliseconds: 200);

  /// The smallest step, in logical pixels, that is taken for a wheel's
  /// notch: browsers move a page by three lines (16 to 20 px each) or by
  /// 100 px for one.
  static const wheelNotch = 32.0;

  /// Steps closer together than this are one burst: a wheel spun fast, or a
  /// trackpad's stream.
  static const wheelBurst = Duration(milliseconds: 100);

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

  /// The glide this scroll view runs, while it runs.
  _WheelGlideActivity? _current;

  // One wheel step reaches every glide around the pointer before it is
  // resolved: the outermost first, since each is in the hit test path
  // before what it wraps. Whether the step is a notch is decided once, by
  // the first.
  static PointerEvent? _step;
  static bool _stepIsNotch = false;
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
    if (event is! PointerScrollEvent) return;
    final original = event.original ?? event;
    if (!identical(original, _step)) {
      _step = original;
      _reached.clear();
      _stepIsNotch = _WheelNotches.isNotch(event);
      if (_stepIsNotch) {
        GestureBinding.instance.pointerSignalResolver.register(event, _resolve);
      }
    }
    if (_stepIsNotch) _reached.add(this);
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
    final glide = _current;
    final running =
        glide != null && !glide.ended && identical(glide.delegate, position)
        ? glide
        : null;
    final from = running?.target ?? position.pixels;
    final target = (from + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // At the end already, and not gliding there: an outer view may move.
    if (running == null && target == position.pixels) return false;
    if (target == from) return true;
    if (reducedMotion) {
      position.pointerScroll(target - position.pixels);
      return true;
    }
    if (running != null) {
      running.retarget(target);
    } else if (position is ScrollPositionWithSingleContext) {
      position.beginActivity(
        _current = _WheelGlideActivity(
          position,
          target: target,
          vsync: position.context.vsync,
        ),
      );
    } else {
      // A position that coordinates others (a nested scroll view's) glides
      // the way it animates.
      unawaited(
        position.animateTo(
          target,
          duration: AppScrollBehavior.wheelDuration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
    return true;
  }

  @override
  void detach() {
    _reached.remove(this);
    super.detach();
  }
}

/// Tells a wheel's notches from the rest of what comes as a mouse's scroll
/// steps.
///
/// Firefox tells no trackpad from a wheel (Flutter's web engine counts
/// every one of its wheel events as a mouse's), and macOS accelerates a
/// real wheel's steps. A wheel moves in notches: steps of one size — a
/// browser's three lines, or its 100 px — far apart when it is turned
/// slowly, close together when it is spun, where the browser may merge two
/// into one step of twice the size. A trackpad sends a step every frame,
/// each of another size, most of them small, and goes on while its
/// momentum dies out.
///
/// So a step is a notch when it is at least [AppScrollBehavior.wheelNotch]
/// and is not part of a stream: a burst of steps
/// ([AppScrollBehavior.wheelBurst] apart at most) in which one was small or
/// was neither the size of the step before it nor a whole multiple of it.
/// A stream lasts until the steps pause. Anything else — when unsure — is
/// not a notch, and lands at once.
abstract final class _WheelNotches {
  static PointerScrollEvent? _last;
  static bool _stream = false;

  static bool isNotch(PointerScrollEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return false;
    if (event.scrollDelta.dx != 0 || event.scrollDelta.dy == 0) return false;
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    if (keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight)) {
      return false;
    }
    final size = event.scrollDelta.dy.abs();
    final last = _last;
    _last = event;
    if (last == null || !_inBurst(last, event)) {
      _stream = false;
    } else if (!_stream && !_sameWheel(size, last.scrollDelta.dy.abs())) {
      _stream = true;
    }
    return !_stream && size >= AppScrollBehavior.wheelNotch;
  }

  /// Whether [event] follows [last] closely, from the same device.
  static bool _inBurst(PointerScrollEvent last, PointerScrollEvent event) {
    if (last.device != event.device) return false;
    final gap = event.timeStamp - last.timeStamp;
    return gap >= Duration.zero && gap < AppScrollBehavior.wheelBurst;
  }

  /// Whether two steps close together are one wheel's notches: both a
  /// notch's size, and one of them the other's size or a whole multiple of
  /// it.
  static bool _sameWheel(double a, double b) {
    const notch = AppScrollBehavior.wheelNotch;
    if (a < notch || b < notch) return false;
    final ratio = a > b ? a / b : b / a;
    return (ratio - ratio.roundToDouble()).abs() <= 0.02 * ratio;
  }
}

/// A glide of a scroll view to a target, which a notch that comes on the
/// way turns towards a new one — the wheel's steps, see
/// [AppScrollBehavior].
///
/// `animateTo` would run a `DrivenScrollActivity`, which the scroll view's
/// content ignores the pointer during, and which starts from rest with a
/// ticker of its own: a notch that retargets it stops the page for a frame
/// and starts it again at full speed. This one runs one ticker from the
/// first notch to the end, leaves the pointer to the content, and turns
/// from where the page is at the speed it has.
///
/// Each leg of the glide is a cubic from the page's position and speed to
/// the target, reached at rest after [AppScrollBehavior.wheelDuration]. A
/// glide from rest starts at three times the leg's average speed — an
/// ease-out cubic, fast off the mark. A notch on the way starts the next
/// leg at the speed the page has, kept between the new leg's average speed,
/// so it never lags, and three times that, beyond which the cubic would
/// overshoot the target.
///
/// A list that corrects its offset while it measures its items (as
/// super_sliver_list does) keeps its correction: the glide moves with it.
class _WheelGlideActivity extends ScrollActivity {
  new(
    ScrollPositionWithSingleContext super.delegate, {
    required double target,
    required TickerProvider vsync,
  }) {
    _startLeg(target, fresh: true);
    _ticker = vsync.createTicker(_tick)..start();
  }

  late final Ticker _ticker;
  late _GlideLeg _leg;

  /// Where the current leg started and ends, and how far the content has
  /// been moved under it since (a list correcting its offset).
  late double _origin;
  late double _to;
  double _shift = 0;

  /// Where the glide put the page last, to tell a correction from its own
  /// steps.
  late double _placed;

  /// When, in the ticker's time, the current leg started; the ticker's
  /// time at its last frame.
  Duration _legStart = Duration.zero;
  Duration _elapsed = Duration.zero;

  double _velocity = 0;

  /// Whether the glide is over: arrived, stopped at an end, or replaced by
  /// another activity — a drag, a jump, a step Flutter lands.
  bool get ended => _ended;
  bool _ended = false;

  ScrollPosition get _position => delegate as ScrollPosition;

  /// Where the glide ends.
  double get target => _to + _shift;

  /// Turns the glide towards [to], from where the page is and at the speed
  /// it has; the new leg starts at the last frame.
  void retarget(double to) {
    _startLeg(to, fresh: false);
    _legStart = _elapsed;
  }

  void _startLeg(double to, {required bool fresh}) {
    const seconds = 0.2;
    assert(
      AppScrollBehavior.wheelDuration.inMicroseconds == seconds * 1e6,
      'a leg is timed in seconds',
    );
    _origin = _placed = _position.pixels;
    _to = to;
    _shift = 0;
    final distance = to - _origin;
    final length = distance.abs();
    final fastest = 3 * length / seconds;
    final slowest = fresh ? fastest : length / seconds;
    final along = distance < 0 ? -_velocity : _velocity;
    final start = along.clamp(slowest, fastest);
    _leg = _GlideLeg(
      distance: distance,
      velocity: distance < 0 ? -start : start,
      seconds: seconds,
    );
  }

  void _tick(Duration elapsed) {
    _elapsed = elapsed;
    _shift += _position.pixels - _placed;
    final t =
        (elapsed - _legStart).inMicroseconds / Duration.microsecondsPerSecond;
    final arrived = t >= _leg.seconds;
    final next = arrived ? _to + _shift : _origin + _shift + _leg.x(t);
    _velocity = arrived ? 0 : _leg.dx(t);
    final overscroll = delegate.setPixels(next);
    _placed = _position.pixels;
    if (overscroll.abs() > precisionErrorTolerance) {
      // An end of the content moved under the glide: stop there.
      delegate.goIdle();
    } else if (arrived) {
      delegate.goBallistic(0);
    }
  }

  @override
  void dispatchOverscrollNotification(
    ScrollMetrics metrics,
    BuildContext context,
    double overscroll,
  ) {
    OverscrollNotification(
      metrics: metrics,
      context: context,
      overscroll: overscroll,
      velocity: velocity,
    ).dispatch(context);
  }

  /// The content keeps the pointer: a click or a hover during a glide
  /// reaches what is under it.
  @override
  bool get shouldIgnorePointer => false;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => _velocity;

  @override
  void dispose() {
    _ended = true;
    _ticker.dispose();
    super.dispose();
  }

  @override
  String toString() => '${describeIdentity(this)}(to ${target.round()})';
}

/// One leg of a glide: [distance] in [seconds], starting at [velocity] and
/// ending at rest — a cubic Hermite curve.
@immutable
final class _GlideLeg {
  const new({
    required this.distance,
    required this.velocity,
    required this.seconds,
  });

  final double distance;
  final double velocity;
  final double seconds;

  /// How far the leg has gone at [t] seconds.
  double x(double t) {
    final s = (t / seconds).clamp(0.0, 1.0);
    final s2 = s * s;
    final s3 = s2 * s;
    return velocity * seconds * (s3 - 2 * s2 + s) +
        distance * (3 * s2 - 2 * s3);
  }

  /// Its speed at [t] seconds.
  double dx(double t) {
    final s = (t / seconds).clamp(0.0, 1.0);
    return velocity * (3 * s * s - 4 * s + 1) +
        distance * 6 * (s - s * s) / seconds;
  }
}
