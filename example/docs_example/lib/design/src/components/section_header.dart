import 'package:flutter/material.dart';

import '../colors.dart';
import '../tokens.dart';
import '../typography.dart';

/// The head of a section, printed like a newspaper's: a 2 px ink rule on
/// top, an optional upper-case eyebrow, the title, and a line under it.
///
/// [dense] is the head of a group inside a list — "Todos 12" over the rows
/// of one kind — a small title with a count and a hairline below.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.trailing,
    this.count,
    this.dense = false,
  });

  final String title;

  /// A word or two over the title, printed in capitals.
  final String? eyebrow;
  final String? subtitle;

  /// An action at the end of the title's line: a button, a menu.
  final Widget? trailing;

  /// How many items the section holds, printed after the title.
  final int? count;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final countText = count == null ? null : groupDigits(count!);

    if (dense) {
      return Semantics(
        header: true,
        child: Container(
          constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
          padding: const EdgeInsets.only(
            top: AppTokens.spaceSmPlus,
            bottom: AppTokens.spaceXs,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.rule, width: AppTokens.hairline),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (countText != null) ...[
                const SizedBox(width: AppTokens.spaceSm),
                Text(
                  countText,
                  style: typo.data.copyWith(color: colors.inkMuted),
                ),
              ],
              const Spacer(),
              ?trailing,
            ],
          ),
        ),
      );
    }

    return Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(height: AppTokens.borderWidth, color: colors.ink),
          const SizedBox(height: AppTokens.spaceSmPlus),
          if (eyebrow != null) ...[
            Text(
              eyebrow!.toUpperCase(),
              style: typo.eyebrow.copyWith(color: colors.inkMuted),
            ),
            const SizedBox(height: AppTokens.spaceXs),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: title,
                    children: [
                      if (countText != null)
                        TextSpan(
                          text: '  $countText',
                          style: typo.data.copyWith(
                            color: colors.inkMuted,
                            fontSize: 14,
                          ),
                        ),
                    ],
                  ),
                  style: theme.textTheme.headlineSmall,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: AppTokens.spaceSm),
                trailing!,
              ],
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text(
              subtitle!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.inkMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// `51024` as `51,024`: a count is read, not computed with.
String groupDigits(int value) {
  final digits = value.abs().toString();
  final grouped = digits.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (match) => '${match[1]},',
  );
  return value < 0 ? '-$grouped' : grouped;
}
