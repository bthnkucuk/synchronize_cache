import 'dart:async';

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/theme.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown_widget/markdown_widget.dart' show highLightSpans;

/// A block of code, printed on its own sheet: a header strip with the
/// language stamped on it and a Copy button, then the code in JetBrains
/// Mono with the syntax in the tone inks. Long lines scroll sideways, with
/// a scrollbar; nothing wraps.
///
/// The docs render every fenced block with it (through
/// [AppMarkdownStyle]); the landing page and screens use it directly.
class AppCodeBlock extends StatefulWidget {
  const new({
    super.key,
    required this.code,
    this.language,
    this.title,
    this.copyable = true,
  });

  final String code;

  /// The fence's language: `dart`, `yaml`, `bash`, `json`, `sql`… Unknown
  /// languages (`mermaid`, `text`) are shown as plain text.
  final String? language;

  /// A file name for the header, e.g. `pubspec.yaml`.
  final String? title;
  final bool copyable;

  @override
  State<AppCodeBlock> createState() => _AppCodeBlockState();
}

class _AppCodeBlockState extends State<AppCodeBlock> {
  final _scroll = ScrollController();
  Timer? _copiedTimer;
  bool _copied = false;

  Object? _spanKey;
  List<InlineSpan>? _spans;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  String get _text => widget.code.replaceAll(RegExp(r'\s+$'), '');

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  List<InlineSpan> _highlighted(AppColors colors, TextStyle font) {
    final language = AppSyntax.languageOf(widget.language);
    final key = (colors.brightness, language, widget.code);
    if (key == _spanKey && _spans != null) return _spans!;
    List<InlineSpan> spans;
    if (language == null) {
      spans = [TextSpan(text: _text)];
    } else {
      try {
        spans = highLightSpans(
          _text,
          language: language,
          theme: AppSyntax.theme(colors),
          textStyle: font,
        );
      } on Object {
        spans = [TextSpan(text: _text)];
      }
    }
    _spanKey = key;
    return _spans = spans;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    // The highlighter merges this over every token's style, so it carries
    // the font only: a color here would paint over the syntax colors.
    final font = typo.code;
    final language = widget.language?.trim();
    final hasHeader =
        (language != null && language.isNotEmpty) ||
        widget.title != null ||
        widget.copyable;

    Widget code = Text.rich(
      TextSpan(
        style: typo.code.copyWith(color: colors.ink),
        children: _highlighted(colors, font),
      ),
      softWrap: false,
    );
    if (SelectionContainer.maybeOf(context) == null) {
      code = SelectionArea(child: code);
    }

    return Container(
      decoration: AppDecorations.raised(colors),
      child: ClipRRect(
        borderRadius: const .all(
          Radius.circular(AppTokens.radiusMd - AppTokens.borderWidth),
        ),
        child: Column(
          crossAxisAlignment: .stretch,
          mainAxisSize: .min,
          children: [
            if (hasHeader)
              Container(
                constraints: const BoxConstraints(
                  minHeight: AppTokens.minTarget,
                ),
                padding: const .only(
                  left: AppTokens.spaceSmPlus,
                  right: AppTokens.spaceXs,
                ),
                decoration: BoxDecoration(
                  color: colors.wash,
                  border: Border(
                    bottom: BorderSide(
                      color: colors.ink,
                      width: AppTokens.borderWidth,
                    ),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 360;
                    return Row(
                      children: [
                        if (language != null && language.isNotEmpty) ...[
                          Flexible(
                            child: AppStamp(language, tone: AppTone.accent),
                          ),
                          const SizedBox(width: AppTokens.spaceSm),
                        ],
                        if (widget.title != null)
                          Expanded(
                            child: Text(
                              widget.title!,
                              maxLines: 1,
                              overflow: .ellipsis,
                              style: typo.data.copyWith(color: colors.inkMuted),
                            ),
                          )
                        else
                          const Spacer(),
                        if (widget.copyable)
                          narrow
                              ? IconButton(
                                  onPressed: _copy,
                                  tooltip: _copied ? 'Copied' : 'Copy',
                                  icon: Icon(
                                    _copied
                                        ? LucideIcons.check
                                        : LucideIcons.copy,
                                    size: AppTokens.iconSm,
                                  ),
                                )
                              : TextButton.icon(
                                  onPressed: _copy,
                                  style: AppButtonStyles.compact(context),
                                  icon: Icon(
                                    _copied
                                        ? LucideIcons.check
                                        : LucideIcons.copy,
                                  ),
                                  label: Text(_copied ? 'Copied' : 'Copy'),
                                ),
                      ],
                    );
                  },
                ),
              ),
            SingleChildScrollView(
              controller: _scroll,
              scrollDirection: .horizontal,
              padding: const .fromLTRB(
                AppTokens.spaceMd,
                AppTokens.spaceSmPlus,
                AppTokens.spaceMd,
                AppTokens.spaceMd,
              ),
              child: code,
            ),
          ],
        ),
      ),
    );
  }
}

/// The syntax colors of [AppCodeBlock]: the tone inks, strong on the light
/// sheet and pastel on the dark one — every one at least 4.5:1 on the
/// code's background.
abstract final class AppSyntax {
  /// highlight.js class names to styles, for [highLightSpans].
  static Map<String, TextStyle> theme(AppColors c) {
    final keyword = TextStyle(color: c.infoText, fontWeight: .w700);
    final string = TextStyle(color: c.positiveText);
    final number = TextStyle(color: c.conflictText);
    final type = TextStyle(color: c.cautionText);
    final comment = TextStyle(color: c.inkMuted);
    final meta = TextStyle(color: c.negativeText);
    return {
      'keyword': keyword,
      'selector-tag': keyword,
      'section': keyword,
      'name': keyword,
      'tag': keyword,
      'attr': TextStyle(color: c.infoText),
      'built_in': type,
      'type': type,
      'class': type,
      'title': type,
      'selector-id': type,
      'selector-class': type,
      'literal': number,
      'number': number,
      'symbol': number,
      'bullet': number,
      'template-variable': number,
      'variable': number,
      'string': string,
      'regexp': string,
      'link': string,
      'meta-string': string,
      'addition': string,
      'comment': comment,
      'quote': comment,
      'doctag': comment,
      'meta': meta,
      'meta-keyword': meta,
      'deletion': meta,
      'emphasis': const TextStyle(fontStyle: .italic),
      'strong': const TextStyle(fontWeight: .w700),
    };
  }

  static const Map<String, String> _aliases = {
    'dart': 'dart',
    'yaml': 'yaml',
    'yml': 'yaml',
    'bash': 'bash',
    'sh': 'bash',
    'shell': 'bash',
    'console': 'bash',
    'zsh': 'bash',
    'json': 'json',
    'sql': 'sql',
    'kotlin': 'kotlin',
    'kt': 'kotlin',
    'swift': 'swift',
    'javascript': 'javascript',
    'js': 'javascript',
    'typescript': 'typescript',
    'ts': 'typescript',
    'html': 'xml',
    'xml': 'xml',
    'css': 'css',
    'diff': 'diff',
    'http': 'http',
    'go': 'go',
    'python': 'python',
    'py': 'python',
  };

  /// The highlighter's name for a fence's language, or null to show it as
  /// plain text.
  static String? languageOf(String? fence) {
    final name = fence?.trim().toLowerCase();
    if (name == null || name.isEmpty) return null;
    return _aliases[name];
  }
}
