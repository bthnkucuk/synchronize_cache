import 'dart:ui' show lerpDouble;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// The shape of every raised thing in Hard Copy: a rounded rectangle with an
/// ink outline and a solid, unblurred shadow offset to the bottom right.
///
/// It is a [ShapeBorder], so Material's own widgets take it through their
/// themes — buttons, cards, chips, dialogs, menus, the navigation indicator
/// — and draw the shadow themselves. [pressOffset] moves the face towards
/// the shadow: a button pressed by the full [shadowOffset] lies flat on the
/// page.
///
/// The shadow is painted outside the widget's box, like a CSS box-shadow:
/// leave [shadowOffset] of room to the right and below. It disappears when
/// the [Material] carrying the shape clips (`clipBehavior` other than
/// [Clip.none]); clip the child instead.
class AppHardShadowBorder extends OutlinedBorder {
  const new({
    super.side,
    this.borderRadius = BorderRadius.zero,
    this.shadowOffset = Offset.zero,
    this.shadowColor = const Color(0x00000000),
    this.pressOffset = Offset.zero,
  });

  /// The usual raised shape: [AppTokens.borderWidth] of [ink], radius
  /// [radius], a [shadow] of [depth].
  factory raised({
    required Color ink,
    required Color shadow,
    double radius = AppTokens.radiusMd,
    double depth = AppTokens.shadowMd,
  }) => AppHardShadowBorder(
    side: BorderSide(color: ink, width: AppTokens.borderWidth),
    borderRadius: .all(Radius.circular(radius)),
    shadowOffset: Offset(depth, depth),
    shadowColor: shadow,
  );

  final BorderRadiusGeometry borderRadius;

  /// Where the shadow sits relative to the resting face.
  final Offset shadowOffset;
  final Color shadowColor;

  /// How far the face has moved towards the shadow, for the press effect.
  final Offset pressOffset;

  RoundedRectangleBorder get _face =>
      RoundedRectangleBorder(side: side, borderRadius: borderRadius);

  @override
  EdgeInsetsGeometry get dimensions => _face.dimensions;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _face.getInnerPath(rect.shift(pressOffset), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _face.getOuterPath(rect.shift(pressOffset), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final face = rect.shift(pressOffset);
    if (shadowColor.a > 0 && shadowOffset != pressOffset) {
      final radius = borderRadius.resolve(textDirection);
      final shadow = Path()..addRRect(radius.toRRect(rect.shift(shadowOffset)));
      final covered = Path()..addRRect(radius.toRRect(face));
      canvas.drawPath(
        Path.combine(PathOperation.difference, shadow, covered),
        Paint()..color = shadowColor,
      );
    }
    _face.paint(canvas, face, textDirection: textDirection);
  }

  @override
  AppHardShadowBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
    Offset? shadowOffset,
    Color? shadowColor,
    Offset? pressOffset,
  }) => AppHardShadowBorder(
    side: side ?? this.side,
    borderRadius: borderRadius ?? this.borderRadius,
    shadowOffset: shadowOffset ?? this.shadowOffset,
    shadowColor: shadowColor ?? this.shadowColor,
    pressOffset: pressOffset ?? this.pressOffset,
  );

  @override
  ShapeBorder scale(double t) => AppHardShadowBorder(
    side: side.scale(t),
    borderRadius: borderRadius * t,
    shadowOffset: shadowOffset * t,
    shadowColor: shadowColor,
    pressOffset: pressOffset * t,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is AppHardShadowBorder) return _lerp(a, this, t);
    if (a is RoundedRectangleBorder) {
      return _lerp(
        AppHardShadowBorder(
          side: a.side,
          borderRadius: a.borderRadius,
          shadowColor: shadowColor.withValues(alpha: 0),
        ),
        this,
        t,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is AppHardShadowBorder) return _lerp(this, b, t);
    if (b is RoundedRectangleBorder) {
      return _lerp(
        this,
        AppHardShadowBorder(
          side: b.side,
          borderRadius: b.borderRadius,
          shadowColor: shadowColor.withValues(alpha: 0),
        ),
        t,
      );
    }
    return super.lerpTo(b, t);
  }

  static AppHardShadowBorder _lerp(
    AppHardShadowBorder a,
    AppHardShadowBorder b,
    double t,
  ) => AppHardShadowBorder(
    side: BorderSide.lerp(a.side, b.side, t),
    borderRadius: BorderRadiusGeometry.lerp(a.borderRadius, b.borderRadius, t)!,
    shadowOffset: Offset.lerp(a.shadowOffset, b.shadowOffset, t)!,
    shadowColor: Color.lerp(a.shadowColor, b.shadowColor, t)!,
    pressOffset: Offset.lerp(a.pressOffset, b.pressOffset, t)!,
  );

  @override
  bool operator ==(Object other) =>
      other is AppHardShadowBorder &&
      other.side == side &&
      other.borderRadius == borderRadius &&
      other.shadowOffset == shadowOffset &&
      other.shadowColor == shadowColor &&
      other.pressOffset == pressOffset;

  @override
  int get hashCode =>
      Object.hash(side, borderRadius, shadowOffset, shadowColor, pressOffset);

  @override
  String toString() =>
      'AppHardShadowBorder($side, $borderRadius, shadow: $shadowOffset '
      '$shadowColor, press: $pressOffset)';
}

/// The outline of a text field, with the hard shadow the focused field
/// gets. Otherwise an [OutlineInputBorder], label notch included.
class AppHardShadowInputBorder extends OutlineInputBorder {
  const new({
    super.borderSide,
    super.borderRadius = const BorderRadius.all(
      Radius.circular(AppTokens.radiusSm),
    ),
    super.gapPadding,
    this.shadowOffset = Offset.zero,
    this.shadowColor = const Color(0x00000000),
  });

  final Offset shadowOffset;
  final Color shadowColor;

  @override
  AppHardShadowInputBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
    Offset? shadowOffset,
    Color? shadowColor,
  }) => AppHardShadowInputBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
    gapPadding: gapPadding ?? this.gapPadding,
    shadowOffset: shadowOffset ?? this.shadowOffset,
    shadowColor: shadowColor ?? this.shadowColor,
  );

  @override
  AppHardShadowInputBorder scale(double t) => AppHardShadowInputBorder(
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
    gapPadding: gapPadding * t,
    shadowOffset: shadowOffset * t,
    shadowColor: shadowColor,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is AppHardShadowInputBorder) return _lerp(a, this, t);
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is AppHardShadowInputBorder) return _lerp(this, b, t);
    return super.lerpTo(b, t);
  }

  static AppHardShadowInputBorder _lerp(
    AppHardShadowInputBorder a,
    AppHardShadowInputBorder b,
    double t,
  ) => AppHardShadowInputBorder(
    borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
    borderRadius: .lerp(a.borderRadius, b.borderRadius, t)!,
    gapPadding: lerpDouble(a.gapPadding, b.gapPadding, t)!,
    shadowOffset: Offset.lerp(a.shadowOffset, b.shadowOffset, t)!,
    shadowColor: Color.lerp(a.shadowColor, b.shadowColor, t)!,
  );

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    if (shadowColor.a > 0 && shadowOffset != Offset.zero) {
      final shadow = Path()
        ..addRRect(borderRadius.toRRect(rect.shift(shadowOffset)));
      final face = Path()..addRRect(borderRadius.toRRect(rect));
      canvas.drawPath(
        Path.combine(PathOperation.difference, shadow, face),
        Paint()..color = shadowColor,
      );
    }
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppHardShadowInputBorder &&
      other.borderSide == borderSide &&
      other.borderRadius == borderRadius &&
      other.gapPadding == gapPadding &&
      other.shadowOffset == shadowOffset &&
      other.shadowColor == shadowColor;

  @override
  int get hashCode => Object.hash(
    borderSide,
    borderRadius,
    gapPadding,
    shadowOffset,
    shadowColor,
  );
}

/// Box decorations for widgets that are not Material: the same outline and
/// hard shadow as [AppHardShadowBorder], as a [BoxDecoration].
abstract final class AppDecorations {
  /// A raised sheet of paper: [AppColors.sheet], an ink outline and a hard
  /// shadow of [depth].
  static BoxDecoration raised(
    AppColors colors, {
    Color? fill,
    Color? outline,
    double radius = AppTokens.radiusMd,
    double depth = AppTokens.shadowMd,
  }) => BoxDecoration(
    color: fill ?? colors.sheet,
    borderRadius: .all(Radius.circular(radius)),
    border: Border.all(
      color: outline ?? colors.ink,
      width: AppTokens.borderWidth,
    ),
    boxShadow: depth == 0 ? null : [hardShadow(colors.shadow, depth)],
  );

  /// A sticker: a tone fill with [AppColors.stickerInk] outline.
  static BoxDecoration sticker(
    AppColors colors,
    AppTone tone, {
    double radius = AppTokens.radiusSm,
    double depth = 0,
  }) => raised(
    colors,
    fill: colors.fill(tone),
    outline: colors.stickerInk,
    radius: radius,
    depth: depth,
  );

  /// A solid, unblurred shadow [depth] to the bottom right.
  static BoxShadow hardShadow(Color color, double depth) =>
      BoxShadow(color: color, offset: Offset(depth, depth));

  /// The focus ring over a control's outline, as a foreground decoration:
  /// [AppTokens.focusWidth] of [AppColors.focus] while [focused], nothing
  /// drawn while not — and a decoration either way. A `Container` whose
  /// foreground decoration came and went built one widget more or less,
  /// and everything under it anew: the control that had just taken the
  /// focus went with it, and the ring stayed over one that had lost it
  /// (QA round 4, N18, N19).
  static BoxDecoration focusRing(
    AppColors colors, {
    required bool focused,
    BorderRadius? radius,
  }) => BoxDecoration(
    borderRadius: radius,
    border: focused
        ? Border.all(color: colors.focus, width: AppTokens.focusWidth)
        : null,
  );
}
