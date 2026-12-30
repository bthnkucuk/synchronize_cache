import 'package:docs_example/design/design.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One experiment of the lab — the earlier demo's `ExperimentCard` on the
/// design's card.
///
/// Every card says the same four things, in the same order, so the reader
/// learns to look for them: what it is, what to do, what should happen, and
/// — the part that matters most in a sync demo — what must *not* happen.
/// An armed experiment is a highlighter sticker with an ARMED stamp.
final class ExperimentCard extends StatelessWidget {
  const new({
    super.key,
    required this.number,
    required this.title,
    required this.doThis,
    required this.youShouldSee,
    required this.mustNotHappen,
    required this.control,
    this.armed = false,
  });

  final int number;
  final String title;
  final String doThis;
  final String youShouldSee;
  final String mustNotHappen;

  /// The switch or the buttons that arm this experiment.
  final Widget control;

  /// Whether the experiment is armed right now.
  final bool armed;

  @override
  Widget build(BuildContext context) => AppCard(
    tone: armed ? AppTone.accent : null,
    // The styles are read inside the card: armed, it is a sticker, printed
    // in the sticker's print in both themes — styles read outside it carry
    // the dark page's near-white ink onto the yellow (QA 2026-09-28 F12).
    child: Builder(builder: _content),
  );

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: .start,
      children: [
        Row(
          children: [
            AppStamp(number.toString().padLeft(2, '0')),
            const SizedBox(width: AppTokens.spaceSm),
            Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            if (armed) ...[
              const SizedBox(width: AppTokens.spaceSm),
              const AppStamp(
                'Armed',
                tone: AppTone.negative,
                icon: LucideIcons.zap,
              ),
            ],
          ],
        ),
        const SizedBox(height: AppTokens.spaceSmPlus),
        _Line(label: 'Do this', text: doThis, icon: LucideIcons.pointer),
        _Line(
          label: 'You should see',
          text: youShouldSee,
          icon: LucideIcons.eye,
        ),
        _Line(
          label: 'What must not happen',
          text: mustNotHappen,
          icon: LucideIcons.ban,
          color: colors.text(AppTone.negative),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        control,
      ],
    );
  }
}

/// One of the card's three lines: an icon, a label, the text.
class _Line extends StatelessWidget {
  const new({
    required this.label,
    required this.text,
    required this.icon,
    this.color,
  });

  final String label;
  final String text;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const .only(bottom: AppTokens.spaceSm),
      child: Row(
        crossAxisAlignment: .start,
        children: [
          Padding(
            padding: const .only(top: 2),
            child: Icon(icon, size: AppTokens.iconSm, color: color),
          ),
          const SizedBox(width: AppTokens.spaceSm),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: text),
                ],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The buttons of an experiment, wrapping on a narrow card.
final class LabButtons extends StatelessWidget {
  const new({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceSm,
    crossAxisAlignment: .center,
    children: children,
  );
}
