import 'package:docs_example/design/src/colors.dart';
import 'package:flutter/material.dart';
import 'package:search_engine/search_engine.dart';

/// How a search hit's text is drawn: the parts that matched are marked
/// with the highlighter — yellow behind sticker ink, a notch bolder — the
/// rest is plain.
///
/// The engine hands the text over as [SearchSegment]s, not markup, so
/// nothing is parsed or escaped, and the glyphs are the row's own, accents
/// and all, however the query was spelled.
class AppSearchMark extends StatelessWidget {
  const new({
    super.key,
    required this.segments,
    this.style,
    this.maxLines,
    this.overflow = TextOverflow.ellipsis,
  });

  final List<SearchSegment> segments;

  /// The style of the unmarked text; the surrounding text style when null.
  final TextStyle? style;

  /// When null, the surrounding [DefaultTextStyle]'s.
  final int? maxLines;
  final TextOverflow overflow;

  /// The style of a matched segment, over [base].
  static TextStyle markStyle(BuildContext context, [TextStyle? base]) {
    final colors = AppColors.of(context);
    final weight = base?.fontWeight ?? FontWeight.w400;
    return TextStyle(
      backgroundColor: colors.accent,
      color: colors.stickerInk,
      fontWeight: weight.value < 600 ? FontWeight.w600 : FontWeight.w700,
    );
  }

  /// [segments] as a span, for a [Text.rich] of your own.
  static TextSpan span(
    BuildContext context,
    List<SearchSegment> segments, {
    TextStyle? style,
  }) {
    final mark = markStyle(context, style);
    return TextSpan(
      style: style,
      children: [
        for (final segment in segments)
          TextSpan(text: segment.text, style: segment.isMatch ? mark : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mark = markStyle(
      context,
      DefaultTextStyle.of(context).style.merge(style),
    );
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final segment in segments)
            TextSpan(text: segment.text, style: segment.isMatch ? mark : null),
        ],
      ),
      maxLines: maxLines,
      overflow: maxLines == null ? null : overflow,
    );
  }
}
