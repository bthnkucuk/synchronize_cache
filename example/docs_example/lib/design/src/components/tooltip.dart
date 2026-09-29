import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// The design's tooltip: Flutter's [Tooltip], drawn by the theme, with a
/// rule Flutter's lacks — **a tooltip ends the moment it cannot be where it
/// points**: when its tickers stop — its tab, its window or its section went
/// out of sight — and when the widget it points at moves.
///
/// Why (QA round 4, N30; N25): a tooltip fades out on a ticker of its own,
/// and a tab out of sight stops its tickers. A tooltip that showed — or was
/// fading — as its tab went never finished: it stayed painted over the tab
/// on screen and its sheets, and it stayed "open". While any tooltip is
/// open, Flutter's app root answers Esc by dismissing tooltips
/// (`WidgetsApp`: `RawTooltip.dismissAllToolTips() ? handled : ignored`),
/// and one that cannot finish is dismissed again at every Esc: no sheet,
/// dialog or panel of the app closed by Esc until that tab was shown again.
/// Flutter's own fix would be a tooltip that ends on stopped tickers, or a
/// root handler that does not count one that cannot finish.
///
/// So this one, once it has shown since the pointer last came to its widget:
/// - **ends at once when its tickers stop** — a new tooltip takes its place,
///   the one that showed goes, with its box and its place in the open
///   tooltips; nothing is painted, nothing swallows Esc;
/// - **ends when it shows on stopped tickers** — a wait that ran out after
///   the tab went (with the accessibility tree on, no pointer leaves a tab
///   that is hidden);
/// - **ends when the widget it points at moves while it shows** — a scroll,
///   a window that closes or fills the row: it would point at nothing, or at
///   another widget that slid under a still pointer.
///
/// The widget under it keeps its state through all of it — its focus, its
/// hover — as a [GlobalKey] carries it from the tooltip that ends to the new
/// one. The tooltip shows again the next time the pointer comes.
///
/// To a screen reader and to a test it is Flutter's: the [message] is the
/// node's tooltip unless [excludeFromSemantics] (a control that says itself
/// what it is), and `find.byTooltip` finds it. An icon button's tooltip is
/// the button's own: [AppIconButton].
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

  @override
  State<AppTooltip> createState() => _AppTooltipState();
}

class _AppTooltipState extends State<AppTooltip> {
  /// The child's place in the tree, whichever tooltip is around it.
  final GlobalKey _child = GlobalKey(debugLabel: 'AppTooltip');

  /// Which tooltip this is: a new one ends the one that showed.
  int _tooltip = 0;

  /// Where the tooltip pointed when it was laid out last since the pointer
  /// last came to the widget — `null`: it has not shown since.
  Offset? _target;

  ValueListenable<TickerModeData>? _tickers;

  bool _ending = false;

  bool get _ticking => _tickers?.value.enabled ?? true;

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
    if (mounted && !_ticking && _target != null) _end();
  }

  /// The pointer comes to the widget: what the tooltip does next is a new
  /// showing, wherever the widget is now.
  void _fresh(PointerEvent _) => _target = null;

  /// Where the tooltip goes — Flutter's own place for it, below or above
  /// the widget — and, as it is laid out each frame it shows, whether it
  /// may stay.
  Offset _position(TooltipPositionContext context) {
    final before = _target;
    _target = context.target;
    if (!_ticking ||
        (before != null &&
            (before - context.target).distance > AppTooltip.still)) {
      _endSoon();
    }
    return positionDependentBox(
      size: context.overlaySize,
      childSize: context.tooltipSize,
      target: context.target,
      verticalOffset: context.verticalOffset,
      preferBelow: context.preferBelow,
    );
  }

  /// Ends the tooltip once this frame is done: it is being laid out.
  void _endSoon() {
    if (_ending) return;
    _ending = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _ending = false;
        if (mounted) _end();
      })
      ..ensureVisualUpdate();
  }

  void _end() => setState(() {
    _tooltip++;
    _target = null;
  });

  @override
  void dispose() {
    _tickers?.removeListener(_tickersChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    // Hit where the tooltip is, as Flutter's tooltip is: nothing beside or
    // behind it changes.
    hitTestBehavior: HitTestBehavior.deferToChild,
    onEnter: _fresh,
    child: Listener(
      onPointerDown: _fresh,
      child: Tooltip(
        key: ValueKey<int>(_tooltip),
        message: widget.message,
        excludeFromSemantics: widget.excludeFromSemantics,
        triggerMode: widget.triggerMode,
        positionDelegate: _position,
        child: KeyedSubtree(key: _child, child: widget.child),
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
      child: Semantics(
        tooltip: tooltip,
        child: AppTooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: button,
        ),
      ),
    );
  }
}

enum _AppIconButtonVariant { standard, filled, filledTonal, outlined }
