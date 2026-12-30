import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One of a few options, shown with what it holds: "Local" or "Server" in
/// the conflict dialog's field-by-field merge editor, a user on the
/// sign-in screen.
///
/// Unselected, a sheet with an ink outline and an empty square; selected,
/// the highlighter yellow with a checked square and a small hard shadow.
/// Put two side by side in a `Row` of `Expanded`s, or several in a `Wrap`.
///
/// A choice that starts work — the user to sign in as — is [selected] at
/// once, and [busy] once the work shows ([AppPendingBuilder]): its square
/// is then a small spinner, in place ([AppButtonProgress]).
class AppChoiceCard extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.value,
    this.icon,
    this.valueMaxLines = 3,
    this.busy = false,
  });

  /// What the option is: "Local", "Server", a user's name. Printed as an
  /// eyebrow.
  final String label;

  /// What it holds: the field's value on that side, "data on this device".
  final String? value;
  final IconData? icon;
  final bool selected;

  /// Null disables it.
  final VoidCallback? onTap;
  final int valueMaxLines;

  /// Whether the work this choice started shows: a spinner in its square.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final ink = selected ? colors.stickerInk : colors.ink;
    final enabled = onTap != null;

    final content = Padding(
      padding: const .all(AppTokens.spaceSmPlus),
      child: Row(
        crossAxisAlignment: .start,
        children: [
          IconTheme.merge(
            data: IconThemeData(
              size: 18,
              color: enabled || busy ? ink : colors.inkDisabled,
            ),
            child: AppButtonProgress(
              busy: busy,
              child: Icon(
                selected ? LucideIcons.squareCheck : LucideIcons.square,
              ),
            ),
          ),
          const SizedBox(width: AppTokens.spaceSm),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              mainAxisSize: .min,
              children: [
                Row(
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 14, color: ink),
                      const SizedBox(width: AppTokens.spaceXs),
                    ],
                    Flexible(
                      child: Text(
                        label.toUpperCase(),
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: typo.eyebrow.copyWith(color: ink),
                      ),
                    ),
                  ],
                ),
                if (value != null) ...[
                  const SizedBox(height: AppTokens.spaceXs),
                  Text(
                    value!,
                    maxLines: valueMaxLines,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.fast),
        constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
        decoration: AppDecorations.raised(
          colors,
          fill: selected ? colors.accent : colors.sheet,
          outline: selected ? colors.stickerInk : colors.ink,
          radius: AppTokens.radiusSm,
          depth: selected ? AppTokens.shadowSm : 0,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            customBorder: const RoundedRectangleBorder(
              borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}
