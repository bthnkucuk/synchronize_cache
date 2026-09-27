import 'package:flutter/material.dart';

import '../colors.dart';
import '../tokens.dart';

/// One row of a list: a todo, a note, a search hit, a sync log entry.
///
/// Rows lie on the page — no outline, no shadow — separated by hairline
/// rules; hovering washes a row, pressing darkens it, a selected row is
/// marked with the highlighter and a 4 px ink bar at its start. The title
/// is Space Grotesk, the subtitle muted Inter, and [meta] — chips, a due
/// date — sits under them.
///
/// A plain box with no intrinsic-size tricks: it works as an item of a
/// `SuperSliverList` or any other sliver list as it is.
class AppListRow extends StatefulWidget {
  const AppListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.meta,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.enabled = true,
    this.dense = false,
    this.showDivider = true,
    this.titleMaxLines = 2,
    this.subtitleMaxLines = 2,
  });

  /// Usually a [Text] or an [AppSearchMark]; styled and clamped here.
  final Widget title;
  final Widget? subtitle;

  /// A checkbox, an icon: aligned with the title's first line.
  final Widget? leading;

  /// An action or two: [IconButton]s, a menu.
  final Widget? trailing;

  /// A line of chips or data under the text.
  final Widget? meta;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool enabled;
  final bool dense;
  final bool showDivider;
  final int titleMaxLines;
  final int subtitleMaxLines;

  @override
  State<AppListRow> createState() => _AppListRowState();
}

class _AppListRowState extends State<AppListRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final muted = !widget.enabled;
    final ink = muted ? colors.inkDisabled : colors.ink;

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DefaultTextStyle.merge(
          style: theme.textTheme.titleMedium!.copyWith(color: ink),
          maxLines: widget.titleMaxLines,
          overflow: TextOverflow.ellipsis,
          child: widget.title,
        ),
        if (widget.subtitle != null) ...[
          const SizedBox(height: AppTokens.space2xs),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium!.copyWith(
              color: muted ? colors.inkDisabled : colors.inkMuted,
            ),
            maxLines: widget.subtitleMaxLines,
            overflow: TextOverflow.ellipsis,
            child: widget.subtitle!,
          ),
        ],
        if (widget.meta != null) ...[
          const SizedBox(height: AppTokens.spaceXs),
          widget.meta!,
        ],
      ],
    );

    final vertical = widget.dense ? AppTokens.spaceSm : AppTokens.spaceSmPlus;
    Widget row = Padding(
      padding: EdgeInsets.fromLTRB(
        AppTokens.spaceMd,
        vertical,
        widget.trailing == null ? AppTokens.spaceMd : AppTokens.spaceXs,
        vertical,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.leading != null) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 24),
              child: IconTheme.merge(
                data: IconThemeData(color: ink),
                child: widget.leading!,
              ),
            ),
            const SizedBox(width: AppTokens.spaceSmPlus),
          ],
          Expanded(child: text),
          if (widget.trailing != null) ...[
            const SizedBox(width: AppTokens.spaceXs),
            IconTheme.merge(
              data: IconThemeData(color: ink),
              child: widget.trailing!,
            ),
          ],
        ],
      ),
    );

    final interactive =
        widget.enabled && (widget.onTap != null || widget.onLongPress != null);
    row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: interactive ? widget.onTap : null,
        onLongPress: interactive ? widget.onLongPress : null,
        onFocusChange: (value) => setState(() => _focused = value),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return colors.ink.withValues(alpha: 0.08);
          }
          if (states.contains(WidgetState.hovered)) return colors.wash;
          return null;
        }),
        child: row,
      ),
    );

    return Semantics(
      selected: widget.selected,
      child: Container(
        constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
        decoration: BoxDecoration(
          color: widget.selected ? colors.selection : null,
          border: Border(
            left: BorderSide(
              color: widget.selected ? colors.ink : Colors.transparent,
              width: 4,
            ),
            bottom: widget.showDivider
                ? BorderSide(color: colors.rule, width: AppTokens.hairline)
                : BorderSide.none,
          ),
        ),
        foregroundDecoration: _focused
            ? BoxDecoration(
                border: Border.all(
                  color: colors.focus,
                  width: AppTokens.focusWidth,
                ),
              )
            : null,
        child: row,
      ),
    );
  }
}
