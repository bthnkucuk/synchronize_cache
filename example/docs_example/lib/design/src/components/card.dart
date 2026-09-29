import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/theme.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/material.dart';

/// A sheet of paper on the page: an ink outline and a hard shadow.
///
/// With [onTap] it is a control: it sinks onto its shadow while pressed,
/// shows a focus ring for the keyboard, and reads as a button to a screen
/// reader. With a [tone] it is a sticker of that tone — the "armed"
/// experiment, a highlighted feature — and what it holds is printed in the
/// sticker's print ([AppTheme.onSticker]) in both themes: sticker ink for
/// text and icons — also text that names a style of the theme — and the
/// tones' paper inks, not the dark page's near-white ones (QA 2026-09-28
/// F12: an armed experiment card was 1.1:1 in the dark theme).
///
/// The shadow is painted outside the card's box: keep
/// [AppTokens.shadowMd] of room to the right and below (list paddings and
/// gaps of [AppTokens.spaceSm] or more do). The card has no margin and no
/// intrinsic-size tricks, so it works as a sliver list item as it is.
class AppCard extends StatefulWidget {
  const new({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.tone,
    this.padding = const EdgeInsets.all(AppTokens.spaceMd),
    this.raised = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// `null` for a plain sheet; a tone for a sticker of that tone.
  final AppTone? tone;
  final EdgeInsetsGeometry padding;

  /// A flat card keeps its outline and drops the shadow: a card inside a
  /// card, or a dense list of them.
  final bool raised;

  /// What a screen reader says for an interactive card, when its content
  /// does not say it well.
  final String? semanticLabel;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _pressed = false;
  bool _focused = false;

  bool get _interactive => widget.onTap != null || widget.onLongPress != null;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tone = widget.tone;
    final fill = tone == null ? colors.sheet : colors.fill(tone);
    final ink = tone == null ? colors.ink : colors.stickerInk;
    final depth = widget.raised ? AppTokens.shadowMd : 0.0;
    final press = _interactive && _pressed ? depth : 0.0;
    const radius = BorderRadius.all(Radius.circular(AppTokens.radiusMd));

    // What the card holds may change height — a scenario's evidence, a
    // run's progress: the card's edge follows it instead of jumping.
    Widget content = DefaultTextStyle.merge(
      style: TextStyle(color: ink),
      child: IconTheme.merge(
        data: IconThemeData(color: ink),
        child: AppAnimatedBody(
          child: Padding(padding: widget.padding, child: widget.child),
        ),
      ),
    );

    if (tone != null) {
      content = Theme(data: AppTheme.onSticker, child: content);
    }

    if (_interactive) {
      content = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onHighlightChanged: (value) => setState(() => _pressed = value),
          onFocusChange: (value) => setState(() => _focused = value),
          customBorder: const RoundedRectangleBorder(borderRadius: radius),
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered)
                ? ink.withValues(alpha: 0.04)
                : null,
          ),
          child: content,
        ),
      );
      content = Semantics(
        button: true,
        label: widget.semanticLabel,
        child: content,
      );
    }

    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.fast),
      curve: AppMotion.enter,
      transform: Matrix4.translationValues(press, press, 0),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: Border.all(color: ink, width: AppTokens.borderWidth),
        boxShadow: depth - press > 0
            ? [AppDecorations.hardShadow(colors.shadow, depth - press)]
            : const [],
      ),
      foregroundDecoration: _focused
          ? BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: colors.focus,
                width: AppTokens.focusWidth,
              ),
            )
          : null,
      child: content,
    );
  }
}
