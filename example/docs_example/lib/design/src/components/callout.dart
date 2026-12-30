import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A note set apart from the text around it: the docs' "> Important: …",
/// and an explanation in a sheet ("Last attempt: no connection…").
///
/// A calm box — sheet, ink outline, no shadow — with a small sticker that
/// carries the [tone], so a long callout stays readable in both themes.
class AppCallout extends StatelessWidget {
  const new({super.key, required this.child, this.tone, this.icon, this.title});

  final Widget child;

  /// `null` for a plain note.
  final AppTone? tone;

  /// Overrides the tone's icon.
  final IconData? icon;
  final String? title;

  static IconData iconFor(AppTone? tone) => switch (tone) {
    null || AppTone.neutral => LucideIcons.stickyNote,
    AppTone.accent => LucideIcons.sparkles,
    AppTone.positive => LucideIcons.lightbulb,
    AppTone.info => LucideIcons.info,
    AppTone.caution => LucideIcons.triangleAlert,
    AppTone.conflict => LucideIcons.gitMerge,
    AppTone.negative => LucideIcons.octagonAlert,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Container(
      width: double.infinity,
      padding: const .all(AppTokens.spaceSmPlus),
      decoration: AppDecorations.raised(
        colors,
        radius: AppTokens.radiusSm,
        depth: 0,
      ),
      child: Row(
        crossAxisAlignment: .start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: .center,
            decoration: AppDecorations.sticker(colors, tone ?? AppTone.neutral),
            child: Icon(
              icon ?? iconFor(tone),
              size: 14,
              color: colors.stickerInk,
            ),
          ),
          const SizedBox(width: AppTokens.spaceSmPlus),
          Expanded(
            child: DefaultTextStyle.merge(
              style: theme.textTheme.bodyMedium,
              child: Column(
                crossAxisAlignment: .start,
                mainAxisSize: .min,
                children: [
                  if (title != null) ...[
                    Text(title!, style: theme.textTheme.titleSmall),
                    const SizedBox(height: AppTokens.spaceXs),
                  ],
                  child,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
