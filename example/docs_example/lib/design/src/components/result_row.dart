import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/card.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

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
///
/// Running is a transient state ([AppSettled]): a scenario that ends within
/// [AppMotion.pendingDelay] goes from its last verdict straight to the new
/// one, with no RUNNING in between and its evidence never taken away
/// meanwhile; one that shows RUNNING shows it at least
/// [AppMotion.pendingMinimum], with the spinner on its own button. The
/// same for a button disabled while another scenario runs. The verdict
/// keeps the room of the widest one, and the button is always there: a
/// verdict that changes never moves the title, nor the rows below.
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

  /// A run, or another scenario's that disables this one's button.
  static bool _busy(_Shown shown) =>
      shown.state == AppResultState.running || !shown.runnable;

  static void _ignore() {}

  @override
  Widget build(BuildContext context) => AppSettled<_Shown>(
    value: (state: state, details: details, runnable: onRun != null),
    isPending: _busy,
    builder: _row,
  );

  Widget _row(BuildContext context, _Shown shown) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final (:state, :details, :runnable) = shown;
    final running = state == AppResultState.running;

    final stamp = running
        ? AppLoadingStamp(state.label)
        : AppStamp(state.label, tone: state.tone, icon: state.icon);
    // The room of the widest verdict, the one shown at its end.
    final verdict = Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        for (final each in AppResultState.values)
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: AppStamp(each.label, tone: each.tone, icon: each.icon),
          ),
        stamp,
      ],
    );
    // Shown runnable, the button runs the scenario — or, while this one or
    // another has just started and is not shown yet, does nothing.
    final VoidCallback? run = running || !runnable ? null : onRun ?? _ignore;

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
                child: verdict,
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
                details,
                style: typo.data.copyWith(color: colors.ink),
              ),
            ),
          ],
          const SizedBox(height: AppTokens.spaceSmPlus),
          OutlinedButton.icon(
            onPressed: run,
            icon: AppButtonProgress(
              busy: running,
              child: const Icon(LucideIcons.play),
            ),
            label: Text(runLabel ?? 'Run $id'),
          ),
        ],
      ),
    );
  }
}

/// What a result row shows: its verdict, its evidence, and whether its
/// button runs.
typedef _Shown = ({AppResultState state, String? details, bool runnable});
