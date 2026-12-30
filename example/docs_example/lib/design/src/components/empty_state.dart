import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// What a screen shows when it has nothing to show — no todos yet, no sync
/// events, no search hits — or when loading it failed.
///
/// An icon on a raised square, a title, a sentence that says what to do,
/// and at most one action. Centered, at most 440 wide, and scrolls when the
/// space is shorter than it is, so it never overflows; in a scroll view,
/// put it in a `SliverFillRemaining(hasScrollBody: false)`.
class AppEmptyState extends StatelessWidget {
  const new({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.tone,
  });

  /// The error state: a tomato sticker instead of the plain square, and
  /// usually a "Try again" [action].
  const new error({
    super.key,
    required this.title,
    this.message,
    this.action,
    this.icon = LucideIcons.triangleAlert,
  }) : tone = AppTone.negative;

  final IconData icon;
  final String title;
  final String? message;

  /// One button, usually a [FilledButton] for the way forward or an
  /// [OutlinedButton] for "Try again".
  final Widget? action;

  /// `null` for a plain sheet square; a tone for a sticker.
  final AppTone? tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final tone = this.tone;
    return Center(
      child: SingleChildScrollView(
        padding: const .all(AppTokens.spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: .min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: .center,
                decoration: tone == null
                    ? AppDecorations.raised(colors)
                    : AppDecorations.sticker(
                        colors,
                        tone,
                        radius: AppTokens.radiusMd,
                        depth: AppTokens.shadowMd,
                      ),
                child: Icon(
                  icon,
                  size: 28,
                  color: tone == null ? colors.ink : colors.stickerInk,
                ),
              ),
              const SizedBox(height: AppTokens.spaceLg),
              Text(
                title,
                style: theme.textTheme.titleLarge,
                textAlign: .center,
              ),
              if (message != null) ...[
                const SizedBox(height: AppTokens.spaceSm),
                Text(
                  message!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.inkMuted,
                  ),
                  textAlign: .center,
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: AppTokens.spaceLg),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
