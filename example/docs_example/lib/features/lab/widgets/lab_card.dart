import 'package:docs_example/design/design.dart';
import 'package:material_ui/material_ui.dart';

/// One card of the Search lab: what it is, why it is worth doing, and the
/// buttons that do it — the earlier demo's `LabCard` on the design's card.
final class LabCard extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.explanation,
    required this.children,
  });

  final String title;

  /// What the buttons below do, and what to watch while they do it.
  final String explanation;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            explanation,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: AppTokens.spaceSmPlus),
          Wrap(
            spacing: AppTokens.spaceSm,
            runSpacing: AppTokens.spaceSm,
            crossAxisAlignment: .center,
            children: children,
          ),
        ],
      ),
    );
  }
}
