import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/components/section_header.dart';
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:material_ui/material_ui.dart';

/// One table of a database, shown row by row: a sheet with a wash head —
/// the table's [name] in mono, [badges] (what the table is about: a
/// strategy, a feature), how many rows it holds — a sentence under it and,
/// for a table that shows several things, each of [features] with its name
/// in bold, then its [rows] with hairlines between, or [empty] when it
/// holds none. [actions] are the table's own buttons (add rows, send them),
/// under the sentence, wrapping on a narrow window.
///
/// A raised sheet like a code block: it holds controls. Keep
/// [AppTokens.shadowMd] of room to the right and below. What changes in
/// its rows — a note that comes, a row that goes — moves its bottom edge
/// over [AppMotion.base] ([AppAnimatedBody]).
///
/// To a screen reader it is a group: the table's name a heading of its own
/// (level 3), every text of the head a node, and every entry of [rows] a
/// node — a row with its title, its stamps and its notes, its chip and its
/// buttons nodes inside it. The heading was a header flag without a node
/// of its own, and nothing below formed one: the whole section was one
/// `<header>` landmark named by all it said, ~1,500 characters (QA round 5,
/// N37).
class AppTableSection extends StatelessWidget {
  const new({
    super.key,
    required this.name,
    required this.rows,
    this.badges = const [],
    this.sentence,
    this.features = const [],
    this.count,
    this.actions = const [],
    this.empty,
  });

  /// The table as SQL has it: `tags`, `checklist_items`.
  final String name;

  /// Stamps after the name: `SERVERWINS`, `BATCH PUSH`.
  final List<AppStamp> badges;

  /// What the table shows, in one sentence.
  final String? sentence;

  /// What each thing it shows is: a name and a sentence.
  final List<(String name, String sentence)> features;

  /// How many rows it holds, printed after the name; `null` for none.
  final int? count;

  /// The table's own buttons.
  final List<Widget> actions;

  /// Usually [AppTableRow]s.
  final List<Widget> rows;

  /// What [rows] being empty means, in words.
  final String? empty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    const radius = Radius.circular(AppTokens.radiusMd);
    final head = Container(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceSmPlus,
        AppTokens.spaceMd,
        AppTokens.spaceSmPlus,
      ),
      decoration: BoxDecoration(
        color: colors.wash,
        borderRadius: const .vertical(top: radius),
        border: Border(
          bottom: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
        ),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Wrap(
            spacing: AppTokens.spaceSm,
            runSpacing: AppTokens.spaceXs,
            crossAxisAlignment: .center,
            children: [
              Semantics(
                container: true,
                header: true,
                headingLevel: 3,
                child: Text.rich(
                  TextSpan(
                    text: name,
                    children: [
                      if (count != null)
                        TextSpan(
                          text: '  ${groupDigits(count!)}',
                          style: typo.data.copyWith(color: colors.inkMuted),
                        ),
                    ],
                  ),
                  style: typo.code.copyWith(
                    color: colors.ink,
                    fontWeight: .w700,
                    height: 1.3,
                  ),
                ),
              ),
              ...badges,
            ],
          ),
          if (sentence != null) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text(sentence!, style: theme.textTheme.bodySmall),
          ],
          for (final (name, what) in features) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$name  ',
                    style: const TextStyle(fontWeight: .w600),
                  ),
                  TextSpan(text: what),
                ],
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceSm),
            Wrap(
              spacing: AppTokens.spaceSm,
              runSpacing: AppTokens.spaceSm,
              children: actions,
            ),
          ],
        ],
      ),
    );
    final body = rows.isEmpty
        ? Padding(
            padding: const .all(AppTokens.spaceMd),
            child: Text(
              empty ?? 'No rows on this device.',
              style: theme.textTheme.bodySmall,
            ),
          )
        : Column(
            crossAxisAlignment: .stretch,
            children: [
              for (final (index, row) in rows.indexed) ...[
                if (index > 0)
                  Divider(
                    height: AppTokens.hairline,
                    thickness: AppTokens.hairline,
                    color: colors.rule,
                  ),
                Semantics(container: true, child: row),
              ],
            ],
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: DecoratedBox(
        decoration: AppDecorations.raised(colors),
        child: AppAnimatedBody(
          child: Column(
            crossAxisAlignment: .stretch,
            mainAxisSize: .min,
            children: [head, body],
          ),
        ),
      ),
    );
  }
}

/// One row of an [AppTableSection]: what it holds ([title], struck through
/// when [deleted]), where it stands ([status], an [AppStatusChip]), its
/// version and its device ([meta] — `updated 14:02:07`, a device stamp),
/// and under it the [notes] — what the server holds, what the last sync did
/// to it ([AppTableNote]) — and its [actions].
///
/// [depth] indents a child row under its parent's: a checklist's items
/// under the checklist. [leading] sits before the title: a checkbox, a
/// colour. At least [AppTokens.minTarget] tall; the chip keeps its place at
/// the end of the title's line, however long the title.
class AppTableRow extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    this.leading,
    this.status,
    this.meta = const [],
    this.notes = const [],
    this.actions = const [],
    this.depth = 0,
    this.deleted = false,
  });

  final String title;
  final Widget? leading;

  /// Where the row stands between this device and the server.
  final Widget? status;

  /// Its version, its device: short texts and stamps.
  final List<Widget> meta;

  /// Lines under it: [AppTableNote]s.
  final List<Widget> notes;

  /// Its buttons.
  final List<Widget> actions;

  /// How deep it hangs under a parent row: 0 for a row of its own.
  final int depth;

  /// Whether it is deleted — here, or a tombstone the server sent.
  final bool deleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final titleStyle = theme.textTheme.titleSmall?.copyWith(
      color: deleted ? colors.inkMuted : colors.ink,
      decoration: deleted ? TextDecoration.lineThrough : null,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppTokens.spaceMd + depth * AppTokens.spaceLg,
          AppTokens.spaceSm,
          AppTokens.spaceMd,
          AppTokens.spaceSm,
        ),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Row(
                crossAxisAlignment: .start,
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: AppTokens.spaceSm),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      children: [
                        Text(title, style: titleStyle),
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: AppTokens.space2xs),
                          Wrap(
                            spacing: AppTokens.spaceSm,
                            runSpacing: AppTokens.space2xs,
                            crossAxisAlignment: .center,
                            children: [
                              for (final item in meta)
                                DefaultTextStyle.merge(
                                  style: AppTypography.of(context).data
                                      .copyWith(color: colors.inkMuted),
                                  child: item,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (status != null) ...[
                    const SizedBox(width: AppTokens.spaceSm),
                    // At most half the line: a long chip ellipsizes rather
                    // than push the title off a narrow window.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth / 2,
                      ),
                      child: status,
                    ),
                  ],
                ],
              ),
            ),
            for (final note in notes) ...[
              const SizedBox(height: AppTokens.spaceSm),
              note,
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: AppTokens.spaceSm),
              Wrap(
                spacing: AppTokens.spaceSm,
                runSpacing: AppTokens.spaceXs,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A line under a row of an [AppTableSection] — what the server holds for
/// it, what the last sync did to it: [label] in the eyebrow's capitals,
/// then [child], on the wash with a 4 px bar in its [tone]'s text colour at
/// its start (ink for [AppTone.neutral]). [action] sits at its end: "See
/// the run".
class AppTableNote extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.child,
    this.tone = AppTone.neutral,
    this.action,
  });

  final String label;
  final Widget child;
  final AppTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final bar = tone == AppTone.neutral ? colors.ink : colors.text(tone);
    return Container(
      padding: const .symmetric(
        horizontal: AppTokens.spaceSmPlus,
        vertical: AppTokens.spaceSm,
      ),
      decoration: BoxDecoration(
        color: colors.wash,
        borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
        border: BorderDirectional(start: BorderSide(color: bar, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Text(
            label.toUpperCase(),
            style: typo.eyebrow.copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: AppTokens.space2xs),
          DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.ink),
            child: child,
          ),
          if (action != null) ...[
            const SizedBox(height: AppTokens.space2xs),
            Align(alignment: AlignmentDirectional.centerStart, child: action),
          ],
        ],
      ),
    );
  }
}
