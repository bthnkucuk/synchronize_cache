import 'package:flutter/foundation.dart' show immutable;
import 'package:markdown/markdown.dart' as md;

/// Anchors the way GitHub makes them — and the docs' own links expect:
/// lower case, punctuation dropped, spaces turned into hyphens, and a
/// heading that repeats an earlier one numbered (`-1`, `-2`).
///
/// One slugger per page: the numbering depends on what came before.
final class HeadingSlugger {
  final _occurrences = <String, int>{};

  /// The anchor of the next heading, [text].
  String slug(String text) {
    final base = slugOf(text);
    var result = base;
    while (_occurrences.containsKey(result)) {
      final count = _occurrences[base]! + 1;
      _occurrences[base] = count;
      result = '$base-$count';
    }
    _occurrences[result] = 0;
    return result;
  }

  /// The anchor of [text] alone, without the numbering.
  static String slugOf(String text) =>
      text.trim().toLowerCase().replaceAll(_dropped, '').replaceAll(' ', '-');

  /// Everything that is not a letter, a digit, a combining mark, `_`, a
  /// space or a hyphen.
  static final _dropped = RegExp(r'[^\p{L}\p{M}\p{N}\p{Pc} \-]', unicode: true);
}

/// A heading of a page, and the anchor that links to it.
@immutable
final class DocHeading {
  const DocHeading({
    required this.level,
    required this.text,
    required this.anchor,
  });

  /// 1 for `#`, 2 for `##`, …
  final int level;
  final String text;
  final String anchor;

  @override
  bool operator ==(Object other) =>
      other is DocHeading &&
      other.level == level &&
      other.text == text &&
      other.anchor == anchor;

  @override
  int get hashCode => Object.hash(level, text, anchor);

  @override
  String toString() => 'DocHeading(h$level #$anchor)';
}

/// A page of the documentation, parsed once: what it renders, its headings
/// with their anchors, and the plain text the search index gets.
///
/// Parsed with the same parser and the same extensions `markdown_widget`
/// renders with, so the headings here are the headings on screen, in the
/// same order.
@immutable
final class DocPage {
  const DocPage._({
    required this.slug,
    required this.markdown,
    required this.title,
    required this.description,
    required this.headings,
    required this.text,
    required this._sections,
  });

  /// Parses [source], the page `docs/<slug>.md` as the repository has it.
  factory DocPage.parse(String slug, String source) {
    final markdown = stripFrontMatter(source);
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parseLines(markdown.split(lineBreak));

    final slugger = HeadingSlugger();
    final headings = <DocHeading>[];
    final sections = <(int, DocHeading)>[];
    final text = StringBuffer();
    String? description;
    for (final node in nodes) {
      final level = node is md.Element ? _headingLevel(node.tag) : null;
      if (level != null) {
        final heading = DocHeading(
          level: level,
          text: _collapse(node.textContent),
          anchor: slugger.slug(node.textContent),
        );
        headings.add(heading);
        sections.add((text.length, heading));
      } else if (description == null && node is md.Element && node.tag == 'p') {
        description = _collapse(_plainText(node));
      }
      text
        ..write(_plainText(node).trimRight())
        ..write('\n');
    }

    return DocPage._(
      slug: slug,
      markdown: markdown,
      title: headings.where((h) => h.level == 1).firstOrNull?.text ?? slug,
      description: description ?? '',
      headings: List.unmodifiable(headings),
      text: text.toString(),
      sections: List.unmodifiable(sections),
    );
  }

  /// The file name without `.md`.
  final String slug;

  /// The source without its front matter: what is rendered.
  final String markdown;

  /// The first `#` heading.
  final String title;

  /// The first paragraph, as plain text.
  final String description;

  /// Every heading, in the order of the page.
  final List<DocHeading> headings;

  /// The whole page as plain text — headings, paragraphs, list items, table
  /// cells and code — one block per line: what the search index holds, and
  /// what a hit's snippet is cut from.
  final String text;

  /// Where each heading's section starts in [text].
  final List<(int, DocHeading)> _sections;

  /// The headings a table of contents lists: `##` and `###`.
  List<DocHeading> get outline => [
    for (final h in headings)
      if (h.level == 2 || h.level == 3) h,
  ];

  /// The anchor of the section [offset] of [text] is in; `null` before the
  /// first `##` — the top of the page, which needs no anchor.
  String? anchorAt(int offset) {
    DocHeading? current;
    for (final (start, heading) in _sections) {
      if (start > offset) break;
      current = heading;
    }
    return current == null || current.level == 1 ? null : current.anchor;
  }

  /// The anchor of the section a search hit's [snippet] was cut from, or
  /// `null` when it cannot be found — the hit then links to the page.
  ///
  /// The snippet is a piece of [text] with an ellipsis where it was cut, so
  /// without the ellipses it is found verbatim.
  String? anchorOfSnippet(String snippet) {
    final piece = snippet.replaceAll('…', '').trim();
    if (piece.isEmpty) return null;
    final offset = text.indexOf(piece);
    return offset < 0 ? null : anchorAt(offset);
  }

  /// How `markdown_widget` splits a page into lines, and so does this.
  static final lineBreak = RegExp(r'(\r?\n)|(\r)');

  /// [source] without a leading `---` front matter block — every page has
  /// one (`sidebar_position: 4`), and CommonMark would draw it as a rule
  /// followed by a heading.
  static String stripFrontMatter(String source) {
    final match = _frontMatter.firstMatch(source);
    return match == null ? source : source.substring(match.end);
  }

  static final _frontMatter = RegExp(
    r'^---\r?\n[\s\S]*?\r?\n---[ \t]*(\r?\n|$)',
  );

  static int? _headingLevel(String tag) => switch (tag) {
    'h1' => 1,
    'h2' => 2,
    'h3' => 3,
    'h4' => 4,
    'h5' => 5,
    'h6' => 6,
    _ => null,
  };

  static String _collapse(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// [node] as text, with a space between table cells and a line break
  /// after every block, so words of different cells or items never run
  /// together.
  static String _plainText(md.Node node) {
    final out = StringBuffer();
    void write(md.Node node) {
      switch (node) {
        case md.Text(:final text):
          out.write(text);
        case md.Element(:final tag, :final children):
          if (tag == 'br' || tag == 'hr') {
            out.write('\n');
            return;
          }
          for (final child in children ?? const <md.Node>[]) {
            write(child);
          }
          if (_cells.contains(tag)) out.write(' ');
          if (_blocks.contains(tag)) out.write('\n');
        default:
          out.write(node.textContent);
      }
    }

    write(node);
    return out.toString();
  }

  static const _cells = {'td', 'th'};
  static const _blocks = {
    'p',
    'li',
    'tr',
    'pre',
    'blockquote',
    'table',
    'thead',
    'tbody',
    'ul',
    'ol',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
  };

  @override
  String toString() => 'DocPage($slug, ${headings.length} headings)';
}
