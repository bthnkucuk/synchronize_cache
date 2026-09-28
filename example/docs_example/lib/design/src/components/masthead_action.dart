import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// One action of the masthead, laid out like every other: hit
/// [AppTokens.minTarget] tall, drawn [AppTokens.mastheadActionHeight] tall
/// and centered on the row, in the masthead's one style — a sheet with a
/// [AppTokens.borderWidth] ink outline, [AppTokens.radiusSm] corners and an
/// [AppTokens.shadowSm] hard shadow; the wash on hover; pressed, the face
/// sinks onto its shadow; the focus ring over the outline. No state changes
/// the size of anything: an action never moves its neighbours.
///
/// `AppMasthead` puts each of its actions in one. The Material buttons and
/// chips a section brings take the style from it through the theme — an
/// `IconButton` becomes a [AppTokens.mastheadActionHeight] square, a
/// `PopupMenuButton` shows its icon that way, a `Chip` is drawn as tall —
/// and the design's own actions (`AppSearchTrigger`, `AppStatusPill`) draw
/// it themselves. Anything else should be drawn in an [AppMastheadFrame].
class AppMastheadAction extends StatelessWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // Themes of their own, not the Theme's: the app bar puts an icon button
    // theme of its own over its actions, which the nearest one overrides.
    return IconButtonTheme(
      data: IconButtonThemeData(style: mastheadIconButtonStyle(colors)),
      child: ChipTheme(
        data: mastheadChipTheme(context, ChipTheme.of(context), colors),
        child: SizedBox(
          height: AppTokens.minTarget,
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
  }
}

/// How far a masthead action is hit beyond its outline, on every side: the
/// outline is [AppTokens.mastheadActionHeight] tall, the hit area
/// [AppTokens.minTarget].
const double mastheadActionSlack =
    (AppTokens.minTarget - AppTokens.mastheadActionHeight) / 2;

/// The box of a masthead action the design draws itself — the search
/// trigger, the status pill: [child] on a sheet with the ink outline and
/// the hard shadow, [AppTokens.mastheadActionHeight] tall and [width] wide
/// when given, hit [mastheadActionSlack] beyond its outline all round.
///
/// With [onTap] it is a button: hovered, the wash; pressed, the face sinks
/// onto the shadow; focused, the focus ring over the outline. None of them
/// changes its size or moves its content against its outline.
class AppMastheadFrame extends StatefulWidget {
  const new({
    super.key,
    required this.child,
    this.onTap,
    this.width,
    this.padding = const .symmetric(horizontal: AppTokens.spaceSmPlus),
  });

  final Widget child;
  final VoidCallback? onTap;

  /// The outline's width; the child's width with [padding] when null.
  final double? width;
  final EdgeInsetsGeometry padding;

  @override
  State<AppMastheadFrame> createState() => _AppMastheadFrameState();
}

class _AppMastheadFrameState extends State<AppMastheadFrame> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final interactive = widget.onTap != null;
    final pressed = interactive && _pressed;
    final box = AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.fast),
      width: widget.width,
      height: AppTokens.mastheadActionHeight,
      padding: widget.padding,
      alignment: .center,
      // Pressed, the face moves onto its shadow: painted, not laid out.
      transform: pressed
          ? Matrix4.translationValues(AppTokens.shadowSm, AppTokens.shadowSm, 0)
          : Matrix4.identity(),
      decoration: AppDecorations.raised(
        colors,
        fill: interactive && _hovered ? colors.wash : colors.sheet,
        radius: AppTokens.radiusSm,
        depth: pressed ? 0 : AppTokens.shadowSm,
      ),
      foregroundDecoration: _focused
          ? BoxDecoration(
              borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
              border: Border.all(
                color: colors.focus,
                width: AppTokens.focusWidth,
              ),
            )
          : null,
      child: widget.child,
    );
    const slack = EdgeInsets.all(mastheadActionSlack);
    if (!interactive) return Padding(padding: slack, child: box);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (value) => setState(() => _hovered = value),
        onFocusChange: (value) => setState(() => _focused = value),
        onHighlightChanged: (value) => setState(() => _pressed = value),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: Padding(padding: slack, child: box),
      ),
    );
  }
}

/// An `IconButton` in the masthead: an [AppTokens.mastheadActionHeight]
/// square in the masthead's style, hit [AppTokens.minTarget] square.
ButtonStyle mastheadIconButtonStyle(AppColors c) {
  bool disabled(Set<WidgetState> s) => s.contains(WidgetState.disabled);
  return ButtonStyle(
    fixedSize: const WidgetStatePropertyAll(
      Size.square(AppTokens.mastheadActionHeight),
    ),
    minimumSize: const WidgetStatePropertyAll(
      Size.square(AppTokens.mastheadActionHeight),
    ),
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    iconSize: const WidgetStatePropertyAll(AppTokens.iconMd),
    backgroundColor: WidgetStateProperty.resolveWith((s) {
      if (disabled(s)) return c.wash;
      return s.contains(WidgetState.hovered) ? c.wash : c.sheet;
    }),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => disabled(s) ? c.inkDisabled : c.ink,
    ),
    iconColor: WidgetStateProperty.resolveWith(
      (s) => disabled(s) ? c.inkDisabled : c.ink,
    ),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(0),
    side: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.focused)) {
        return BorderSide(color: c.focus, width: AppTokens.focusWidth);
      }
      return BorderSide(
        color: disabled(s) ? c.inkDisabled : c.ink,
        width: AppTokens.borderWidth,
      );
    }),
    shape: WidgetStateProperty.resolveWith(
      (s) => _mastheadShape(
        c,
        pressed: s.contains(WidgetState.pressed),
        flat: disabled(s),
      ),
    ),
    tapTargetSize: .padded,
    // Material's padded target is 48; one step denser, it is minTarget.
    visualDensity: const VisualDensity(horizontal: -1, vertical: -1),
    animationDuration: Duration.zero,
    splashFactory: NoSplash.splashFactory,
  );
}

/// A `Chip` in the masthead — a user's name in a menu: as tall as every
/// other action at any text size, in the masthead's style.
ChipThemeData mastheadChipTheme(
  BuildContext context,
  ChipThemeData base,
  AppColors c,
) {
  final label = TextPainter(
    text: TextSpan(
      text: 'Hg',
      style: DefaultTextStyle.of(context).style.merge(base.labelStyle),
    ),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: .ltr,
    maxLines: 1,
  )..layout();
  final labelPadding = base.labelPadding ?? EdgeInsets.zero;
  // The chip pads its label by its outline's width as well.
  final vertical = math.max(
    0.0,
    (AppTokens.mastheadActionHeight -
            label.height -
            labelPadding.vertical -
            2 * AppTokens.borderWidth) /
        2,
  );
  label.dispose();
  return base.copyWith(
    padding: EdgeInsets.symmetric(
      horizontal: AppTokens.spaceSm,
      vertical: vertical,
    ),
    color: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return c.wash;
      return s.contains(WidgetState.hovered) ? c.wash : c.sheet;
    }),
    // One width in every state: the chip's outline is part of its size.
    side: WidgetStateBorderSide.resolveWith(
      (s) => BorderSide(
        color: s.contains(WidgetState.focused) ? c.focus : c.ink,
        width: AppTokens.borderWidth,
      ),
    ),
    shape: WidgetStateOutlinedBorder.resolveWith(
      (s) => _mastheadShape(c, pressed: s.contains(WidgetState.pressed)),
    ),
  );
}

/// The outline of a Material action in the masthead: [AppTokens.radiusSm]
/// corners, an [AppTokens.shadowSm] hard shadow — the face on it when
/// [pressed], none when [flat].
AppHardShadowBorder _mastheadShape(
  AppColors c, {
  required bool pressed,
  bool flat = false,
}) => AppHardShadowBorder(
  borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
  shadowOffset: flat
      ? Offset.zero
      : const Offset(AppTokens.shadowSm, AppTokens.shadowSm),
  shadowColor: c.shadow,
  pressOffset: pressed
      ? const Offset(AppTokens.shadowSm, AppTokens.shadowSm)
      : Offset.zero,
);

/// The masthead's actions in a row, each centered on its height: [gap]
/// apart, from one hit area to the next — an action with nothing to show
/// (no width) takes no gap.
class AppMastheadActionRow extends MultiChildRenderObjectWidget {
  const new({super.key, required this.gap, required super.children});

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderActionRow(gap: gap, textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderActionRow)
      ..gap = gap
      ..textDirection = Directionality.of(context);
  }
}

final class _ActionSlot extends ContainerBoxParentData<RenderBox> {}

final class _RenderActionRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ActionSlot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ActionSlot> {
  new({required this._gap, required this._textDirection});

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ActionSlot) child.parentData = _ActionSlot();
  }

  Iterable<RenderBox> get _children sync* {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      yield child;
    }
  }

  /// The row's width for children [widthOf] wide: the gap between two that
  /// have a width.
  double _width(Iterable<double> widths) {
    var width = 0.0;
    var shown = 0;
    for (final w in widths) {
      if (w <= 0) continue;
      if (shown++ > 0) width += _gap;
      width += w;
    }
    return width;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _width([for (final c in _children) c.getMinIntrinsicWidth(height)]);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _width([for (final c in _children) c.getMaxIntrinsicWidth(height)]);

  @override
  double computeMinIntrinsicHeight(double width) => _children.fold(
    0,
    (h, c) => math.max(h, c.getMinIntrinsicHeight(double.infinity)),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _children.fold(
    0,
    (h, c) => math.max(h, c.getMaxIntrinsicHeight(double.infinity)),
  );

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    final sizes = [for (final c in _children) c.getDryLayout(loose)];
    return constraints.constrain(
      Size(
        _width([for (final s in sizes) s.width]),
        sizes.fold(0, (h, s) => math.max(h, s.height)),
      ),
    );
  }

  @override
  void performLayout() {
    final loose = BoxConstraints(maxHeight: constraints.maxHeight);
    for (final child in _children) {
      child.layout(loose, parentUsesSize: true);
    }
    size = constraints.constrain(
      Size(
        _width([for (final c in _children) c.size.width]),
        _children.fold(0, (h, c) => math.max(h, c.size.height)),
      ),
    );
    final ltr = _textDirection == TextDirection.ltr;
    var x = 0.0;
    var shown = 0;
    for (final child in _children) {
      final w = child.size.width;
      if (w > 0 && shown++ > 0) x += _gap;
      (child.parentData! as _ActionSlot).offset = Offset(
        ltr ? x : size.width - x - w,
        (size.height - child.size.height) / 2,
      );
      x += w;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
