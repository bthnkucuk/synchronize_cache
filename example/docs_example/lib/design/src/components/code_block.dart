import 'dart:async';

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/highlighter.dart'
    deferred as highlighter;
import 'package:docs_example/design/src/components/selection_area.dart';
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/theme.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A block of code, printed on its own sheet: a header strip with the
/// language stamped on it and a Copy button, then the code in JetBrains
/// Mono with the syntax in the tone inks. Long lines scroll sideways, with
/// a scrollbar; nothing wraps.
///
/// The docs render every fenced block with it (through
/// [AppMarkdownStyle]); the landing page and screens use it directly.
///
/// A piece of code is highlighted once for the whole app: a block built
/// again — scrolled back into view, laid out ahead of the reader, shown in
/// the other theme — only colors what the highlighter found the first time.
///
/// The highlighter is a part of its own on the web — it knows 190
/// languages, a fifth of the app — downloaded the first time a block in a
/// language it knows is built: until it is there, the code is in plain
/// ink, and it takes its colors when it arrives. The text, its font and so
/// its layout are the same either way.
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

  /// Loads the highlighter now instead of when the first block is built:
  /// what a native build does before its first frame, where the code is in
  /// the binary and this completes at once. A download that fails leaves
  /// the blocks in plain ink, and the next block built tries again.
  static Future<void> loadHighlighter() => _Highlighter.load();

  /// Makes the blocks behave as before the highlighter arrived — plain ink,
  /// then its colors once [loadHighlighter] has completed again — for a
  /// test of that first visit. The code itself stays loaded.
  @visibleForTesting
  static void debugForgetHighlighter() => _Highlighter.forget();

  @override
  State<AppCodeBlock> createState() => _AppCodeBlockState();
}

class _AppCodeBlockState extends State<AppCodeBlock> {
  final _scroll = ScrollController();
  Timer? _copiedTimer;
  bool _copied = false;

  // The spans of the last build, and what they were made from.
  _Highlighting? _highlighting;
  AppColors? _colors;
  TextStyle? _font;
  List<InlineSpan>? _spans;

  @override
  void initState() {
    super.initState();
    // Colors once the highlighter is there; the first block with a
    // language it knows asks for it — a stack trace or a mermaid chart is
    // plain text, and downloads nothing.
    _Highlighter.ready.addListener(_highlighterArrived);
    _askForHighlighter();
  }

  @override
  void didUpdateWidget(AppCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language) _askForHighlighter();
  }

  void _askForHighlighter() {
    if (_Highlighter.ready.value) return;
    if (AppSyntax.languageOf(widget.language) == null) return;
    unawaited(_Highlighter.load());
  }

  @override
  void dispose() {
    _Highlighter.ready.removeListener(_highlighterArrived);
    _copiedTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _highlighterArrived() {
    if (mounted) setState(() {});
  }

  String get _text => widget.code.replaceAll(_trailingSpace, '');

  static final _trailingSpace = RegExp(r'\s+$');

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  /// The code in the syntax colors of [colors], in [font]: the app's
  /// highlighting of it ([_Highlighting.of]), colored once per theme.
  List<InlineSpan> _highlighted(AppColors colors, TextStyle font) {
    final language = AppSyntax.languageOf(widget.language);
    if (language == null || !_Highlighter.ready.value) {
      return [TextSpan(text: _text)];
    }
    final highlighting = _Highlighting.of(_text, language);
    final spans = _spans;
    if (spans != null &&
        identical(highlighting, _highlighting) &&
        identical(colors, _colors) &&
        font == _font) {
      return spans;
    }
    _highlighting = highlighting;
    _colors = colors;
    _font = font;
    return _spans = highlighting.spans(colors, font);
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
      code = AppSelectionArea(child: code);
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
                        // The stamp at its own width, at most a third of the
                        // header. A flexible stamp would split the free room
                        // with the flexible child after it, and the half it
                        // does not use would be left after Copy.
                        if (language != null && language.isNotEmpty) ...[
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth / 3,
                            ),
                            child: AppStamp(language, tone: AppTone.accent),
                          ),
                          const SizedBox(width: AppTokens.spaceSm),
                        ],
                        // Everything that is left — the file name, or
                        // nothing — so Copy always ends the header.
                        Expanded(
                          child: widget.title == null
                              ? const SizedBox.shrink()
                              : Text(
                                  widget.title!,
                                  maxLines: 1,
                                  overflow: .ellipsis,
                                  style: typo.data.copyWith(
                                    color: colors.inkMuted,
                                  ),
                                ),
                        ),
                        if (widget.copyable)
                          narrow
                              ? AppIconButton(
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
  /// How many times the highlighter has run: tests count it.
  @visibleForTesting
  static int get highlighterRuns => _Highlighting.runs;

  /// highlight.js class names to styles, for the highlighter.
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

/// What the highlighter found in a piece of code: its text in runs, each
/// with the highlight.js class that colors it, or none.
///
/// It does not depend on the theme — the colors are applied when a block is
/// built ([spans]) — so a piece of code is highlighted once for the whole
/// app. The highlightings are kept in one cache, by language and text, the
/// least recently used out first: a block that is built again — scrolled
/// back into view, laid out ahead of the reader by a sliver list that
/// measures its items, shown in the other theme, on another page — finds
/// its highlighting there.
///
/// The key holds the text itself, not a hash of it: two blocks whose hashes
/// collide are still two blocks.
final class _Highlighting {
  const new _(this._runs);

  /// Blocks remembered: several times the longest docs page's.
  static const _capacity = 256;
  static final _cache = <(String, String), _Highlighting>{};

  /// How many times the highlighter has run.
  static int runs = 0;

  final List<(String, String?)> _runs;

  /// [code] in [language], highlighted — from the cache when it was before.
  static _Highlighting of(String code, String language) {
    final key = (language, code);
    final cached = _cache.remove(key);
    if (cached != null) return _cache[key] = cached;
    final highlighting = _highlight(code, language);
    _cache[key] = highlighting;
    if (_cache.length > _capacity) _cache.remove(_cache.keys.first);
    return highlighting;
  }

  /// A style of its own for every class [AppSyntax.theme] colors, standing
  /// for that class: the highlighter's spans are read back into runs by
  /// them. A class the theme does not color gets none, as it does in a
  /// colored run — the highlighter then colors a nested token by its own
  /// class instead.
  static final Map<String, TextStyle> _markers = {
    for (final name in AppSyntax.theme(AppColors.light).keys)
      name: TextStyle(debugLabel: name),
  };
  static final Map<TextStyle, String> _classOf = Map.identity()
    ..addEntries(_markers.entries.map((e) => MapEntry(e.value, e.key)));

  static _Highlighting _highlight(String code, String language) {
    runs++;
    final result = <(String, String?)>[];
    void read(InlineSpan span) {
      if (span is! TextSpan) return;
      final text = span.text;
      if (text != null && text.isNotEmpty) {
        result.add((text, _classOf[span.style]));
      }
      span.children?.forEach(read);
    }

    try {
      highlighter
          .highlight(code, language: language, theme: _markers)
          .forEach(read);
    } on Object {
      return _Highlighting._([(code, null)]);
    }
    return _Highlighting._(result);
  }

  /// The runs in the syntax colors of [colors], in [font]: what
  /// markdown_widget's `highLightSpans` makes with the same theme and style.
  List<InlineSpan> spans(AppColors colors, TextStyle font) {
    final styles = {
      for (final MapEntry(:key, :value) in AppSyntax.theme(colors).entries)
        key: value.merge(font),
    };
    return [
      for (final (text, name) in _runs)
        TextSpan(text: text, style: name == null ? null : styles[name]),
    ];
  }
}

/// The highlighter's part ([highlighter]): loaded once for the whole app,
/// by the first block built — or by [AppCodeBlock.loadHighlighter].
abstract final class _Highlighter {
  /// Whether the highlighter is there. The blocks on screen listen, and
  /// take their colors when it arrives.
  static final ready = ValueNotifier<bool>(false);

  static Future<void>? _loading;

  /// Loads the highlighter — once; when it is there, a future of the
  /// caller's own zone, not the one it was downloaded in.
  static Future<void> load() => ready.value
      ? Future<void>.value()
      : _loading ??= highlighter.loadLibrary().then(
          (_) => ready.value = true,
          // Offline: the blocks stay in plain ink, and the next one built
          // asks again.
          onError: (Object _) => _loading = null,
        );

  static void forget() {
    _loading = null;
    ready.value = false;
  }
}
