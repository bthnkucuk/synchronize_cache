import 'package:flutter/material.dart';
import 'package:markdown_widget/markdown_widget.dart';

import '../colors.dart';
import '../tokens.dart';
import '../typography.dart';
import 'callout.dart';
import 'code_block.dart';

/// How the docs pages render Markdown with `markdown_widget`, in the
/// theme's fonts and inks.
///
/// Use both halves: [of] is the [MarkdownConfig] (paragraphs, headings,
/// code, links, lists, tables), [generator] the [MarkdownGenerator] that
/// spaces the blocks and turns every blockquote into an [AppCallout]:
///
/// ```dart
/// MarkdownWidget(
///   data: page,
///   config: AppMarkdownStyle.of(context, onLinkTap: openLink),
///   markdownGenerator: AppMarkdownStyle.generator(),
/// )
/// ```
///
/// Strip the front matter (`---\nsidebar_position: …\n---`) before
/// rendering; CommonMark would draw it as a rule and a heading.
abstract final class AppMarkdownStyle {
  /// The configuration for the theme [context] is in. [onLinkTap] gets
  /// every link's `href`; without it links open in the browser, which is
  /// wrong for the docs' own `./page.md#anchor` links.
  static MarkdownConfig of(
    BuildContext context, {
    ValueChanged<String>? onLinkTap,
  }) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final text = theme.textTheme;
    final prose = typo.prose.copyWith(color: colors.ink);
    TextStyle heading(TextStyle? style) => style!.copyWith(color: colors.ink);

    return MarkdownConfig(
      configs: [
        PConfig(textStyle: prose),
        _Heading(
          'h1',
          heading(text.headlineLarge),
          const EdgeInsets.only(bottom: AppTokens.spaceXs),
          HeadingDivider(space: 10, color: colors.ink, height: 2),
        ),
        _Heading(
          'h2',
          heading(text.headlineSmall),
          const EdgeInsets.only(top: AppTokens.spaceLg),
          HeadingDivider(space: 8, color: colors.rule, height: 1),
        ),
        _Heading(
          'h3',
          heading(text.titleLarge),
          const EdgeInsets.only(top: AppTokens.spaceMd),
          _noRule,
        ),
        _Heading(
          'h4',
          heading(text.titleMedium).copyWith(fontSize: 17),
          const EdgeInsets.only(top: AppTokens.spaceSmPlus),
          _noRule,
        ),
        _Heading(
          'h5',
          heading(text.titleMedium),
          const EdgeInsets.only(top: AppTokens.spaceSm),
          _noRule,
        ),
        _Heading(
          'h6',
          heading(text.titleSmall),
          const EdgeInsets.only(top: AppTokens.spaceSm),
          _noRule,
        ),
        PreConfig(
          builder: (code, language) => AppCodeBlock(
            code: code,
            language: language.isEmpty ? null : language,
          ),
        ),
        CodeConfig(
          style: typo.codeInline.copyWith(
            color: colors.ink,
            backgroundColor: colors.wash,
          ),
        ),
        LinkConfig(
          style: TextStyle(
            color: colors.link,
            decoration: TextDecoration.underline,
            decorationColor: colors.link,
            decorationThickness: 1.5,
          ),
          onTap: onLinkTap,
        ),
        BlockquoteConfig(
          sideColor: colors.ink,
          textColor: colors.ink,
          sideWith: 4,
          padding: const EdgeInsets.fromLTRB(16, 2, 0, 2),
          margin: const EdgeInsets.symmetric(vertical: 4),
        ),
        ListConfig(
          marginLeft: 28,
          marginBottom: 6,
          marker: (ordered, depth, index) => _marker(
            ordered: ordered,
            depth: depth,
            index: index,
            colors: colors,
            prose: prose,
            typo: typo,
          ),
        ),
        TableConfig(
          defaultColumnWidth: const MinColumnWidth(
            IntrinsicColumnWidth(),
            FixedColumnWidth(320),
          ),
          border: TableBorder.symmetric(
            inside: BorderSide(color: colors.rule, width: AppTokens.hairline),
          ),
          headerRowDecoration: BoxDecoration(color: colors.wash),
          headerStyle: text.titleSmall!.copyWith(color: colors.ink),
          bodyStyle: text.bodyMedium!.copyWith(color: colors.ink),
          headPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          bodyPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          wrapper: (table) => AppTableFrame(child: table),
        ),
        HrConfig(height: AppTokens.borderWidth, color: colors.ink),
      ],
    );
  }

  /// The generator: blocks [AppTokens.spaceSm] apart, blockquotes as
  /// [AppCallout]s. A quote that starts with "Important", "Warning" or
  /// "Caution" is a caution callout, "Note" or "Info" an info one, "Tip" a
  /// positive one, "Danger" a negative one; any other is a plain note.
  static MarkdownGenerator generator({RichTextBuilder? richTextBuilder}) =>
      MarkdownGenerator(
        linesMargin: const EdgeInsets.symmetric(vertical: AppTokens.spaceSm),
        richTextBuilder: richTextBuilder,
        generators: [
          SpanNodeGeneratorWithTag(
            tag: MarkdownTag.blockquote.name,
            generator: (element, config, visitor) =>
                _CalloutNode(calloutTone(element.textContent), config, visitor),
          ),
        ],
      );

  /// The tone of a blockquote from its first word.
  static AppTone? calloutTone(String text) {
    final first = text.trimLeft().toLowerCase();
    bool starts(List<String> words) => words.any(first.startsWith);
    if (starts(['important', 'warning', 'caution', 'attention'])) {
      return AppTone.caution;
    }
    if (starts(['danger', 'breaking'])) return AppTone.negative;
    if (starts(['note', 'info'])) return AppTone.info;
    if (starts(['tip', 'good to know'])) return AppTone.positive;
    return null;
  }

  static Widget _marker({
    required bool ordered,
    required int depth,
    required int index,
    required AppColors colors,
    required TextStyle prose,
    required AppTypography typo,
  }) {
    final line = (prose.fontSize ?? 17) * (prose.height ?? 1.65);
    if (ordered) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Align(
          alignment: Alignment.topRight,
          child: Text(
            '${index + 1}.',
            style: prose.copyWith(
              fontFamily: typo.data.fontFamily,
              fontSize: (prose.fontSize ?? 17) - 2,
              color: colors.inkMuted,
            ),
          ),
        ),
      );
    }
    final dot = switch (depth % 3) {
      0 => Container(width: 6, height: 6, color: colors.ink),
      1 => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          border: Border.all(color: colors.ink, width: 1.5),
        ),
      ),
      _ => Container(width: 8, height: 2, color: colors.ink),
    };
    return Padding(
      padding: EdgeInsets.only(top: line / 2 - 3),
      child: Align(alignment: Alignment.topCenter, child: dot),
    );
  }
}

/// An invisible rule: markdown_widget applies a heading's padding only
/// when the heading has a divider.
final HeadingDivider _noRule = HeadingDivider(
  space: 0,
  color: const Color(0x00000000),
  height: 0,
);

class _Heading extends HeadingConfig {
  const _Heading(this.tag, this.style, this.padding, [this.divider]);

  @override
  final String tag;

  @override
  final TextStyle style;

  @override
  final EdgeInsets padding;

  @override
  final HeadingDivider? divider;
}

/// The frame of a docs table: an ink outline around the table, which
/// scrolls sideways when it is wider than the column. Cells wrap at 320.
class AppTableFrame extends StatelessWidget {
  const AppTableFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.sheet,
        borderRadius: const BorderRadius.all(
          Radius.circular(AppTokens.radiusSm),
        ),
        border: Border.all(color: colors.ink, width: AppTokens.borderWidth),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.all(
          Radius.circular(AppTokens.radiusSm - AppTokens.borderWidth / 2),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: child,
        ),
      ),
    );
  }
}

class _CalloutNode extends ElementNode {
  _CalloutNode(this.tone, this.config, this.visitor);

  final AppTone? tone;
  final MarkdownConfig config;
  final WidgetVisitor visitor;

  @override
  InlineSpan build() => WidgetSpan(
    child: AppCallout(
      tone: tone,
      child: ProxyRichText(
        childrenSpan,
        richTextBuilder: visitor.richTextBuilder,
      ),
    ),
  );

  @override
  TextStyle? get style =>
      TextStyle(color: config.blockquote.textColor).merge(parentStyle);
}
