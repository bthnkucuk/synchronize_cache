import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/card.dart';
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Where a scenario run stands.
enum AppResultState {
  notRun('Not run', AppTone.neutral, LucideIcons.circleDashed),
  running('Running', AppTone.info, LucideIcons.loaderCircle),
  pass('Pass', AppTone.positive, LucideIcons.check),
  fail('Fail', AppTone.negative, LucideIcons.x);

  const new(this.label, this.tone, this.icon);

  final String label;
  final AppTone tone;
  final IconData icon;
}

/// One scenario of a runner: its id and title, what it expects, a stamp
/// with the verdict, the evidence, and the button that runs it.
///
/// The stamp reads "PASS", "FAIL", "RUNNING" or "NOT RUN"; a screen reader
/// hears "S3 result: PASS", and so does a test looking for
/// `find.bySemanticsLabel('S3 result: PASS')`.
class AppResultRow extends StatelessWidget {
  const new({
    super.key,
    required this.id,
    required this.title,
    required this.state,
    this.expectation,
    this.details,
    this.onRun,
    this.runLabel,
  });

  /// Short and stable: `S3`, `U1`.
  final String id;
  final String title;
  final AppResultState state;

  /// The behaviour the scenario checks, in one sentence.
  final String? expectation;

  /// The evidence of the last run: what was observed, or why it failed.
  final String? details;

  /// Runs the scenario; null disables the button (another one is running).
  final VoidCallback? onRun;
  final String? runLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final running = state == AppResultState.running;

    final Widget stamp;
    if (running && !AppMotion.reduced(context)) {
      stamp = AppStamp(
        state.label,
        tone: state.tone,
        leading: SizedBox.square(
          dimension: 11,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colors.stickerInk,
          ),
        ),
      );
    } else {
      stamp = AppStamp(state.label, tone: state.tone, icon: state.icon);
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: .start,
        mainAxisSize: .min,
        children: [
          Row(
            crossAxisAlignment: .start,
            children: [
              Padding(
                padding: const .only(top: 1),
                child: Text(
                  id,
                  style: typo.data.copyWith(
                    color: colors.inkMuted,
                    fontWeight: .w700,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: AppTokens.spaceSm),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              const SizedBox(width: AppTokens.spaceSm),
              Semantics(
                label: '$id result: ${state.label.toUpperCase()}',
                excludeSemantics: true,
                child: stamp,
              ),
            ],
          ),
          if (expectation != null) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text('Expected: $expectation', style: theme.textTheme.bodySmall),
          ],
          if (details != null) ...[
            const SizedBox(height: AppTokens.spaceSmPlus),
            Container(
              width: double.infinity,
              padding: const .symmetric(
                horizontal: AppTokens.spaceSmPlus,
                vertical: AppTokens.spaceSm,
              ),
              decoration: BoxDecoration(
                color: colors.wash,
                borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
                border: Border(
                  left: BorderSide(
                    color: state == AppResultState.fail
                        ? colors.negativeText
                        : colors.ink,
                    width: 4,
                  ),
                ),
              ),
              child: Text(
                details!,
                style: typo.data.copyWith(color: colors.ink),
              ),
            ),
          ],
          if (onRun != null || running) ...[
            const SizedBox(height: AppTokens.spaceSmPlus),
            OutlinedButton.icon(
              onPressed: running ? null : onRun,
              icon: const Icon(LucideIcons.play),
              label: Text(runLabel ?? 'Run $id'),
            ),
          ],
        ],
      ),
    );
  }
}
