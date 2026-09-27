import 'package:flutter/material.dart';

import '../colors.dart';
import '../typography.dart';

/// The mark and the wordmark of offline_first_sync_drift.
///
/// The mark is two sheets: the original in front, and its copy, in the
/// highlighter yellow, slipped down and to the right — a copy that drifted,
/// which is the hard shadow of every raised thing in the app. The wordmark
/// is the package's name in JetBrains Mono Bold, "sync_drift" marked with
/// the highlighter.
///
/// [AppLogo.new] stacks the name on two lines, for the app bar;
/// [AppLogo.hero] prints it on one, for the landing page; [AppLogo.mark]
/// is the mark alone.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 30})
    : showWordmark = true,
      stacked = true;

  const AppLogo.hero({super.key, this.size = 56})
    : showWordmark = true,
      stacked = false;

  const AppLogo.mark({super.key, this.size = 30})
    : showWordmark = false,
      stacked = true;

  /// The mark's edge; the wordmark scales with it.
  final double size;
  final bool showWordmark;
  final bool stacked;

  static const String name = 'offline_first_sync_drift';

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final mark = CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(colors),
    );
    if (!showWordmark) {
      return Semantics(label: name, image: true, child: mark);
    }
    final typo = AppTypography.of(context);
    final fontSize = stacked ? size * 0.44 : size * 0.52;
    final base = typo.code.copyWith(
      fontSize: fontSize,
      height: 1.12,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      color: colors.ink,
    );
    final marked = base.copyWith(
      color: colors.stickerInk,
      backgroundColor: colors.accent,
    );
    final words = stacked
        ? Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'offline_first\n'),
                TextSpan(text: 'sync_drift', style: marked),
              ],
            ),
            style: base,
            maxLines: 2,
            softWrap: false,
          )
        : Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'offline_first_'),
                TextSpan(text: 'sync_drift', style: marked),
              ],
            ),
            style: base,
            maxLines: 1,
            softWrap: false,
          );
    return Semantics(
      label: name,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          mark,
          SizedBox(width: size * 0.36),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: words,
            ),
          ),
        ],
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.colors);

  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 28;
    final stroke = (2 * u).clamp(1.5, 4.0);
    final radius = Radius.circular(2 * u);

    void sheet(Rect rect, Color fill, Color ink) {
      final rrect = RRect.fromRectAndRadius(rect, radius);
      canvas
        ..drawRRect(rrect, Paint()..color = fill)
        ..drawRRect(
          rrect.deflate(stroke / 2),
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke,
        );
    }

    // The copy, drifted.
    sheet(
      Rect.fromLTWH(8 * u, 8 * u, 19 * u, 19 * u),
      colors.accent,
      colors.stickerInk,
    );
    // The original.
    sheet(
      Rect.fromLTWH(1 * u, 1 * u, 19 * u, 19 * u),
      colors.sheet,
      colors.ink,
    );
    // Two lines of text on it, when there is room to see them.
    if (size.width >= 20) {
      final line = Paint()
        ..color = colors.ink
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.square;
      canvas
        ..drawLine(Offset(6 * u, 8 * u), Offset(15 * u, 8 * u), line)
        ..drawLine(Offset(6 * u, 13 * u), Offset(12 * u, 13 * u), line);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => oldDelegate.colors != colors;
}
