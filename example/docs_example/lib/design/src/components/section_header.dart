import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:material_ui/material_ui.dart';

/// The head of a section, printed like a newspaper's: a 2 px ink rule on
/// top, an optional upper-case eyebrow, the title, and a line under it.
///
/// [dense] is the head of a group inside a list — "Todos 12" over the rows
/// of one kind — a small title with a count and a hairline below.
class AppSectionHeader extends StatelessWidget {
  const new({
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
        container: true,
        header: true,
        child: Container(
          constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
          padding: const .only(
            top: AppTokens.spaceSmPlus,
            bottom: AppTokens.spaceXs,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colors.rule, width: AppTokens.hairline),
            ),
          ),
          child: Row(
            crossAxisAlignment: .center,
            children: [
              Flexible(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: .ellipsis,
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
      container: true,
      header: true,
      child: Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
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
            crossAxisAlignment: .center,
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

/// [count] with its noun: `1 document`, `1,234 documents` — [one] for one,
/// [many] (the noun with an `s`, unless given) for any other count.
String counted(int count, String one, {String? many}) =>
    '${groupDigits(count)} ${nounOf(count, one, many: many)}';

/// The noun for [count] things, for a count written some other way: [one]
/// for one, [many] (the noun with an `s`, unless given) for any other.
String nounOf(int count, String one, {String? many}) =>
    count == 1 ? one : many ?? '${one}s';

/// `51024` as `51,024`: a count is read, not computed with.
String groupDigits(int value) {
  final digits = value.abs().toString();
  final grouped = digits.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (match) => '${match[1]},',
  );
  return value < 0 ? '-$grouped' : grouped;
}
