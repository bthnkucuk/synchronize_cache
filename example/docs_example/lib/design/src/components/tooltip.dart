import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The design's tooltip: Flutter's tooltip — its waits, its gestures, its
/// fade, the theme's box ([TooltipThemeData]) — with two rules Flutter's
/// lacks.
///
/// **1. It ends the moment it cannot be where it points** (QA round 4,
/// N30; N25): when its tickers stop — its tab, its window or its section
/// went out of sight — and when the widget it points at moves. A tooltip
/// fades on a ticker of its own, and a tab out of sight stops its tickers:
/// Flutter's, showing or fading as its tab went, never finished — it stayed
/// painted over the tab on screen and stayed "open", and while one is open
/// Flutter's app root answers Esc by dismissing tooltips
/// (`WidgetsApp`: `RawTooltip.dismissAllToolTips() ? handled : ignored`):
/// no sheet, dialog or panel of the app closed by Esc until that tab was
/// shown again. So this one, once it has shown since the pointer last came:
/// - **ends at once when its tickers stop** — its box goes, nothing is
///   painted, nothing swallows Esc;
/// - **ends when it would show on stopped tickers** — a wait that ran out
///   after the tab went (with the accessibility tree on, no pointer leaves a
///   tab that is hidden);
/// - **ends when the widget it points at moves while it shows** — a scroll,
///   a window that closes or fills the row: it would point at nothing, or at
///   another widget that slid under a still pointer.
///
/// It shows again the next time the pointer comes.
///
/// **2. Its box is no part of the semantics tree, and neither is anything
/// that holds it** (QA round 5, N34). Flutter's tooltip (3.47) puts its box
/// in the overlay through an `OverlayPortal`, whose overlay child always
/// carries a semantics annotation of its own (`traversalChildIdentifier`,
/// set whatever the child holds): beside it the route's scope
/// (`Semantics(sortKey:)`, which had merged into the node above) is no
/// longer compatible, and forms a node of its own — the page's whole
/// subtree moved under a new node while a tooltip showed. With the tree on,
/// a browser blurs the element with its focus when the element, or one it
/// is in, moves: a focused control lost the focus to the page's body — a
/// dialog's opener ~0.3 s after the focus came back to it, when its own
/// tooltip showed under the resting pointer (N18) — and a focused text
/// field had its whole text selected, replaced by the next key. This one
/// puts its box in the overlay as Flutter's tooltip once did, an
/// [OverlayEntry] — under [ExcludeSemantics], so the tree does not change
/// at all while it shows. The message is the control's own: its node's
/// `tooltip`, unless [excludeFromSemantics] (a control that says itself
/// what it is).
///
/// To a test it is Flutter's: `find.byTooltip` finds it by its message (see
/// [build]), and [AppTooltipState.ensureTooltipVisible] shows it. An icon
/// button's tooltip is the button's own: [AppIconButton].
class AppTooltip extends StatefulWidget {
  const new({
    super.key,
    required this.message,
    this.excludeFromSemantics = false,
    this.triggerMode,
    required this.child,
  });

  /// What it says.
  final String message;

  /// Whether a screen reader leaves the message out — the control says it
  /// itself.
  final bool excludeFromSemantics;

  /// How a touch shows it; the theme's when `null` (a mouse shows it on
  /// hover whatever this says).
  final TooltipTriggerMode? triggerMode;

  final Widget child;

  /// How far the widget may move under a showing tooltip before it ends:
  /// less is a rounding of the layout.
  static const double still = 1;

  /// Dismisses every tooltip that shows or waits to — a navigation, a
  /// maximize — as `Tooltip.dismissAllToolTips` does Flutter's. Whether one
  /// showed.
  static bool dismissAll() => AppTooltipState._dismissAll();

  @override
  State<AppTooltip> createState() => AppTooltipState();
}

/// The state of an [AppTooltip]: [ensureTooltipVisible] shows it.
class AppTooltipState extends State<AppTooltip>
    with SingleTickerProviderStateMixin {
  /// The tooltips that show, fade, or wait to show.
  static final Set<AppTooltipState> _live = {};

  /// Whether one of [_live] shows — its box in the overlay.
  static bool get _anyShows => _live.any((state) => !state._fade.isDismissed);

  /// Esc dismisses a tooltip that shows when nothing on the way to the
  /// root of the focus tree took it — a field, a palette, a route's own
  /// dismissal (whose navigation dismisses the tooltips anyway) — as
  /// Flutter's app root does for its own tooltips (WCAG 1.4.13: content on
  /// hover can be dismissed without moving the pointer). A tooltip
  /// dismissed that way fades out and is gone: no Esc is ever taken by one
  /// that cannot finish (QA round 4, N30).
  static KeyEventResult _escape(KeyEvent event) =>
      (event is KeyDownEvent || event is KeyRepeatEvent) &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          _dismissAll()
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  static var _listening = false;

  static void _listen() {
    final shows = _anyShows;
    if (shows == _listening) return;
    _listening = shows;
    if (shows) {
      FocusManager.instance.addLateKeyEventHandler(_escape);
    } else {
      FocusManager.instance.removeLateKeyEventHandler(_escape);
    }
  }

  static bool _dismissAll() {
    final shown = _anyShows;
    for (final state in _live.toList()) {
      state._dismiss();
    }
    return shown;
  }

  late final AnimationController _fade = AnimationController(
    duration: const Duration(milliseconds: 150),
    reverseDuration: const Duration(milliseconds: 75),
    vsync: this,
  )..addStatusListener(_faded);

  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _fade,
    curve: Curves.fastOutSlowIn,
  );

  OverlayEntry? _entry;
  Timer? _timer;
  LongPressGestureRecognizer? _longPress;
  TapGestureRecognizer? _tap;

  /// The mice over the widget: while one is, a touch's timer does not end
  /// the tooltip.
  final Set<int> _hovering = {};

  /// Where the tooltip points — the widget's center and size in the
  /// overlay — measured as it shows and after each frame it shows; `null`
  /// while it does not.
  Offset? _target;
  Size _targetSize = Size.zero;

  /// Which showing the frame watch is for ([_watchTarget]): an old watch
  /// stops when the tooltip ended and showed again.
  int _showing = 0;

  ValueListenable<TickerModeData>? _tickers;

  /// The theme's, read at each build.
  TooltipThemeData _theme = const TooltipThemeData();
  _TooltipBox? _box;
  bool _visible = true;

  bool get _ticking => _tickers?.value.enabled ?? true;

  Duration get _hoverDelay => _theme.waitDuration ?? Duration.zero;
  Duration get _touchDelay =>
      _theme.showDuration ?? const Duration(milliseconds: 1500);
  Duration get _dismissDelay =>
      _theme.exitDuration ?? const Duration(milliseconds: 100);
  TooltipTriggerMode get _triggerMode =>
      widget.triggerMode ?? _theme.triggerMode ?? TooltipTriggerMode.longPress;

  @override
  void initState() {
    super.initState();
    // A press anywhere else dismisses it, as Flutter's: global routes hear
    // a pointer after everything it hit.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_globalPointer);
  }

  @override
  void didUpdateWidget(AppTooltip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A box that shows says the new words from the next frame: the overlay
    // cannot be rebuilt while this is (the status pill's reason changes
    // under a showing tooltip).
    if (_entry != null && oldWidget.message != widget.message) {
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => _entry?.markNeedsBuild(),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickers = TickerMode.getValuesNotifier(context);
    if (identical(tickers, _tickers)) return;
    _tickers?.removeListener(_tickersChanged);
    _tickers = tickers..addListener(_tickersChanged);
  }

  /// The tickers stopped — the tab, the window, the section went out of
  /// sight: a tooltip that showed ends now, in the build that hides it.
  void _tickersChanged() {
    if (mounted && !_ticking) _end();
  }

  /// Shows the tooltip if it does not show — as Flutter's
  /// `ensureTooltipVisible`: it stays until it is dismissed. `false` when
  /// it showed already.
  bool ensureTooltipVisible() {
    _timer?.cancel();
    _timer = null;
    if (_fade.isForwardOrCompleted) return false;
    _show(delay: Duration.zero);
    return true;
  }

  // ---------------------------------------------------------------------
  // Showing and ending.

  void _show({required Duration delay, Duration? touchDelay}) {
    void show() {
      if (!mounted) return;
      _timer?.cancel();
      _timer = null;
      // A wait that ran out out of sight — or a widget that is not laid
      // out, or has no overlay: nothing to point at.
      if (!_ticking || !_visible || !_measure()) {
        _end();
        return;
      }
      _fade.forward();
      _timer = touchDelay == null ? null : Timer(touchDelay, _dismiss);
    }

    _live.add(this);
    if (_fade.isDismissed && delay > Duration.zero) {
      _timer?.cancel();
      _timer = Timer(delay, show);
    } else {
      show();
    }
  }

  /// Fades it out — after [delay] — as Flutter's does.
  void _dismiss({Duration delay = Duration.zero}) {
    _timer?.cancel();
    _timer = null;
    if (_fade.isForwardOrCompleted) {
      if (delay > Duration.zero) {
        _timer = Timer(delay, _fade.reverse);
      } else {
        _fade.reverse();
      }
    } else if (_fade.isDismissed) {
      _live.remove(this);
    }
  }

  /// Ends it at once: no fade, no wait — its box is gone this frame.
  void _end() {
    _timer?.cancel();
    _timer = null;
    _target = null;
    _hovering.clear();
    if (!_fade.isDismissed) _fade.value = 0;
    _faded(AnimationStatus.dismissed);
  }

  void _faded(AnimationStatus status) {
    if (status.isDismissed) {
      _entry?.remove();
      _entry?.dispose();
      _entry = null;
      _live.remove(this);
    } else if (_entry == null) {
      final overlay = Overlay.maybeOf(context);
      if (overlay == null) return;
      _entry = OverlayEntry(builder: _buildBox);
      overlay.insert(_entry!);
      _watchTarget(++_showing);
      if (!widget.excludeFromSemantics) {
        unawaited(SemanticsService.tooltip(widget.message));
      }
    }
    _listen();
  }

  /// Where the widget is in the overlay, now; `false` when it cannot say.
  bool _measure() {
    final box = context.findRenderObject();
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return false;
    if (overlay is! RenderBox || !overlay.attached) return false;
    final transform = box.getTransformTo(overlay);
    if (transform.determinant() == 0) return false;
    _target = MatrixUtils.transformPoint(
      transform,
      box.size.center(Offset.zero),
    );
    _targetSize = box.size;
    return true;
  }

  /// After every frame it shows: the widget must be where it pointed — or
  /// the tooltip ends.
  void _watchTarget(int showing) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _entry == null || showing != _showing) return;
      final before = _target;
      if (!_ticking ||
          !_measure() ||
          before == null ||
          (before - _target!).distance > AppTooltip.still) {
        _end();
        return;
      }
      _watchTarget(showing);
    });
  }

  // ---------------------------------------------------------------------
  // Pointers, as Flutter's tooltip hears them.

  void _enter(PointerEnterEvent event) {
    _hovering.add(event.device);
    // One hovered tooltip at a time, as Flutter's.
    final others = [
      for (final state in _live)
        if (state != this && state._hovering.isEmpty) state,
    ];
    for (final state in others) {
      state._dismiss();
    }
    _show(delay: others.isNotEmpty ? Duration.zero : _hoverDelay);
  }

  void _exit(PointerExitEvent event) {
    if (_hovering.isEmpty) return;
    _hovering.remove(event.device);
    if (_hovering.isEmpty) _dismiss(delay: _dismissDelay);
  }

  void _pointerDown(PointerDownEvent event) {
    // The kinds that do not hover.
    const kinds = <PointerDeviceKind>{
      PointerDeviceKind.invertedStylus,
      PointerDeviceKind.stylus,
      PointerDeviceKind.touch,
      PointerDeviceKind.unknown,
      PointerDeviceKind.trackpad,
    };
    switch (_triggerMode) {
      case TooltipTriggerMode.longPress:
        (_longPress ??= LongPressGestureRecognizer(
            debugOwner: this,
            supportedDevices: kinds,
          ))
          ..onLongPressCancel = _pressedAway
          ..onLongPress = _longPressed
          ..onLongPressUp = _pressUp
          ..addPointer(event);
      case TooltipTriggerMode.tap:
        (_tap ??= TapGestureRecognizer(
            debugOwner: this,
            supportedDevices: kinds,
          ))
          ..onTapCancel = _pressedAway
          ..onTap = _tapped
          ..addPointer(event);
      case TooltipTriggerMode.manual:
        break;
    }
  }

  void _globalPointer(PointerEvent event) {
    if (_tap?.primaryPointer == event.pointer ||
        _longPress?.primaryPointer == event.pointer) {
      return;
    }
    if (event is! PointerDownEvent) return;
    if (_timer == null && _fade.isDismissed) return;
    _pressedAway();
  }

  /// A press that is no trigger of this tooltip.
  void _pressedAway() {
    _dismiss();
    _hovering.clear();
  }

  void _tapped() {
    if (_fade.isDismissed && (_theme.enableFeedback ?? true)) {
      Feedback.forTap(context);
    }
    _show(
      delay: Duration.zero,
      touchDelay: _hovering.isEmpty ? _touchDelay : null,
    );
  }

  void _longPressed() {
    if (_fade.isDismissed && (_theme.enableFeedback ?? true)) {
      Feedback.forLongPress(context);
    }
    _show(delay: Duration.zero);
  }

  void _pressUp() {
    if (_hovering.isEmpty) _dismiss(delay: _touchDelay);
  }

  // ---------------------------------------------------------------------

  /// The box, in the overlay: out of the semantics tree, out of the way of
  /// the pointer.
  Widget _buildBox(BuildContext context) => Positioned.fill(
    bottom: MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0,
    child: ExcludeSemantics(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _TooltipPlacement(
            target: _target ?? Offset.zero,
            targetSize: _targetSize,
            verticalOffset: _theme.verticalOffset ?? 24,
            preferBelow: _theme.preferBelow ?? true,
          ),
          child: FadeTransition(opacity: _opacity, child: _box),
        ),
      ),
    ),
  );

  @override
  void deactivate() {
    _end();
    super.deactivate();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_globalPointer);
    _tickers?.removeListener(_tickersChanged);
    _end();
    _longPress?.onLongPressCancel = null;
    _longPress?.dispose();
    _tap?.onTapCancel = null;
    _tap?.dispose();
    _opacity.dispose();
    _fade.dispose();
    _live.remove(this);
    _listen();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _theme = TooltipTheme.of(context);
    _visible = TooltipVisibility.of(context);
    // The box, drawn with the look of the place it points from (a window
    // of its own theme included).
    _box = _TooltipBox.of(context, widget.message);
    if (widget.message.isEmpty) return widget.child;
    final hovered = _ExclusiveMouseRegion(
      onEnter: _enter,
      onExit: _exit,
      child: Listener(
        onPointerDown: _pointerDown,
        behavior: HitTestBehavior.opaque,
        child: Semantics(
          tooltip: widget.excludeFromSemantics ? null : widget.message,
          child: widget.child,
        ),
      ),
    );
    // `find.byTooltip` matches `RawTooltip` by `semanticsTooltip`. Wrapping
    // `hovered` in a pass-through `RawTooltip` subclass names this widget for
    // tests without adding a second overlay or duplicating semantics.
    return _TooltipMarker(semanticsTooltip: widget.message, child: hovered);
  }
}

/// Pass-through [RawTooltip] marker so `find.byTooltip` matches [AppTooltip]
/// even when [AppTooltip.excludeFromSemantics] is true.
final class _TooltipMarker extends RawTooltip {
  const new({required super.semanticsTooltip, required super.child})
    : super(tooltipBuilder: _unusedTooltip);

  static Widget _unusedTooltip(BuildContext context, Animation<double> _) =>
      const SizedBox.shrink();

  @override
  State<RawTooltip> createState() => _TooltipMarkerState();
}

final class _TooltipMarkerState extends State<RawTooltip> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// Where the box goes: Flutter's place for a tooltip — below the widget,
/// or above it when there is no room — [verticalOffset] from its center.
class _TooltipPlacement extends SingleChildLayoutDelegate {
  const new({
    required this.target,
    required this.targetSize,
    required this.verticalOffset,
    required this.preferBelow,
  });

  final Offset target;
  final Size targetSize;
  final double verticalOffset;
  final bool preferBelow;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => positionDependentBox(
    size: size,
    childSize: childSize,
    target: target,
    verticalOffset: verticalOffset,
    preferBelow: preferBelow,
  );

  @override
  bool shouldRelayout(_TooltipPlacement oldDelegate) =>
      target != oldDelegate.target ||
      targetSize != oldDelegate.targetSize ||
      verticalOffset != oldDelegate.verticalOffset ||
      preferBelow != oldDelegate.preferBelow;
}

/// A [MouseRegion] that hears the pointer only when it is the innermost
/// one hit — a tooltip inside another's widget shows alone — as Flutter's
/// tooltip's own region does.
class _ExclusiveMouseRegion extends MouseRegion {
  const new({super.onEnter, super.onExit, super.child});

  @override
  _RenderExclusiveMouseRegion createRenderObject(BuildContext context) =>
      _RenderExclusiveMouseRegion(onEnter: onEnter, onExit: onExit);
}

class _RenderExclusiveMouseRegion extends RenderMouseRegion {
  new({super.onEnter, super.onExit});

  static bool _outermost = true;
  static bool _foundInnermost = false;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    var hit = false;
    final outermost = _outermost;
    _outermost = false;
    if (size.contains(position)) {
      hit =
          hitTestChildren(result, position: position) || hitTestSelf(position);
      if ((hit || behavior == HitTestBehavior.translucent) &&
          !_foundInnermost) {
        _foundInnermost = true;
        result.add(BoxHitTestEntry(this, position));
      }
    }
    if (outermost) {
      _outermost = true;
      _foundInnermost = false;
    }
    return hit;
  }
}

/// The tooltip's box, as the theme draws it ([TooltipThemeData]) — and as
/// Flutter's [Tooltip] draws it where the theme says nothing.
class _TooltipBox extends StatelessWidget {
  const new _({
    required this.message,
    required this.constraints,
    required this.textStyle,
    required this.textAlign,
    required this.decoration,
    required this.padding,
    required this.margin,
  });

  /// The box [context]'s theme draws for [message].
  factory of(BuildContext context, String message) {
    final theme = Theme.of(context);
    final tooltip = TooltipTheme.of(context);
    final desktop = switch (theme.platform) {
      .macOS || .linux || .windows => true,
      .android || .fuchsia || .iOS => false,
    };
    final dark = theme.brightness == Brightness.dark;
    return _TooltipBox._(
      message: message,
      constraints:
          tooltip.constraints ?? BoxConstraints(minHeight: desktop ? 24 : 32),
      textStyle:
          tooltip.textStyle ??
          theme.textTheme.bodyMedium!.copyWith(
            color: dark ? Colors.black : Colors.white,
            fontSize: desktop ? 12 : 14,
          ),
      textAlign: tooltip.textAlign ?? TextAlign.start,
      decoration:
          tooltip.decoration ??
          BoxDecoration(
            color: dark
                ? Colors.white.withValues(alpha: 0.9)
                : Colors.grey[700]!.withValues(alpha: 0.9),
            borderRadius: const BorderRadius.all(Radius.circular(4)),
          ),
      padding:
          tooltip.padding ??
          EdgeInsets.symmetric(horizontal: desktop ? 8 : 16, vertical: 4),
      margin: tooltip.margin ?? EdgeInsets.zero,
    );
  }

  final String message;
  final BoxConstraints constraints;
  final TextStyle textStyle;
  final TextAlign textAlign;
  final Decoration decoration;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: constraints,
    child: DefaultTextStyle(
      style: textStyle,
      textAlign: textAlign,
      child: Container(
        decoration: decoration,
        padding: padding,
        margin: margin,
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(message, style: textStyle, textAlign: textAlign),
        ),
      ),
    ),
  );
}

/// The design's icon button: Flutter's [IconButton] — 44 square, flat ink,
/// the theme's — always with a [tooltip], an [AppTooltip]: it ends when its
/// tab goes out of sight or the button moves.
///
/// The tooltip is the button's own, as [IconButton.tooltip] is: to a screen
/// reader the button and its tooltip are one node, and `find.byTooltip`
/// finds it. [IconButton]'s own `tooltip:` is not used in the app — its
/// tooltip is Flutter's, which a tab out of sight never lets finish.
class AppIconButton extends StatelessWidget {
  /// A flat icon button.
  const new({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize,
  }) : _variant = _AppIconButtonVariant.standard;

  /// An ink square ([IconButton.filled]).
  const new filled({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize,
  }) : _variant = _AppIconButtonVariant.filled;

  /// A yellow square ([IconButton.filledTonal]).
  const new filledTonal({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize,
  }) : _variant = _AppIconButtonVariant.filledTonal;

  /// An outlined square ([IconButton.outlined]).
  const new outlined({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize,
  }) : _variant = _AppIconButtonVariant.outlined;

  final Widget icon;

  /// What the button does, in a few words: its tooltip, and its name to a
  /// screen reader.
  final String tooltip;

  /// `null`: disabled.
  final VoidCallback? onPressed;

  final double? iconSize;

  final _AppIconButtonVariant _variant;

  @override
  Widget build(BuildContext context) {
    final button = switch (_variant) {
      .standard => IconButton(
        icon: icon,
        iconSize: iconSize,
        onPressed: onPressed,
      ),
      .filled => IconButton.filled(
        icon: icon,
        iconSize: iconSize,
        onPressed: onPressed,
      ),
      .filledTonal => IconButton.filledTonal(
        icon: icon,
        iconSize: iconSize,
        onPressed: onPressed,
      ),
      .outlined => IconButton.outlined(
        icon: icon,
        iconSize: iconSize,
        onPressed: onPressed,
      ),
    };
    // One node: the button's, with its tooltip — what IconButton's own
    // tooltip, built inside the button's node, gives a screen reader.
    return MergeSemantics(
      child: AppTooltip(message: tooltip, child: button),
    );
  }
}

enum _AppIconButtonVariant { standard, filled, filledTonal, outlined }
