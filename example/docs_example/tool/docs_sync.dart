/// Copies the repository's `docs/*.md` into the app's `assets/docs/` and
/// writes the manifest the app reads them by — or, with `check`, says
/// whether the copies are stale without touching them.
///
/// `sync_docs.dart` is the command; this is the library its test runs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:docs_example/core/seo/description.dart';
import 'package:markdown/markdown.dart' as md;

/// Where a page is listed: its group in the sidebar and its short title.
///
/// The groups and titles are the old VitePress site's (`adbc744`,
/// `docs-site/.vitepress/config.ts`), the one place they were written down;
/// pages that came later joined the group they read with. The groups follow
/// [groups], and within a group the pages follow their `sidebar_position`
/// (a page without one last, a tie by file name — `migration` and
/// `search-engine` share 12, but in different groups), so reading "next"
/// walks the sidebar from top to bottom.
const sidebar = <String, ({String group, String label})>{
  'quick-start': (group: 'Getting Started', label: 'Quick Start'),
  'database-tables': (group: 'Getting Started', label: 'Database & Tables'),
  'simple-cache': (group: 'Guides', label: 'Simple Cache'),
  'advanced-cache': (group: 'Guides', label: 'Advanced Cache'),
  'conflict-resolution': (group: 'Guides', label: 'Conflict Resolution'),
  'backend-transport': (group: 'Guides', label: 'Backend & Transport'),
  'flutter-integration': (group: 'Guides', label: 'Flutter Integration'),
  'testing': (group: 'Guides', label: 'Testing'),
  'search-engine': (group: 'Guides', label: 'Search'),
  'sync-engine': (group: 'Deep Dive', label: 'SyncEngine Lifecycle'),
  'events-exceptions': (group: 'Deep Dive', label: 'Events & Exceptions'),
  'performance': (group: 'Deep Dive', label: 'Performance & Optimization'),
  'migration': (group: 'Deep Dive', label: 'Migration & Schema'),
  'architecture': (group: 'Deep Dive', label: 'Architecture & Internals'),
  'troubleshooting': (group: 'Reference', label: 'Troubleshooting & FAQ'),
  'comparison': (group: 'Reference', label: 'vs Alternatives'),
};

/// The groups, in the order the sidebar shows them.
const groups = ['Getting Started', 'Guides', 'Deep Dive', 'Reference'];

/// What a search engine shows under a page's title, for the pages whose
/// first paragraph does not say what they are about — the quick start opens
/// with "Run:" over an install command. A page's own front matter
/// (`description:`) comes first, and these come before the first paragraph.
const descriptions = <String, String>{
  'quick-start':
      'Install offline_first_sync_drift, add sync columns to a drift table, '
      'register it with a SyncEngine over REST, then read, write and sync '
      'offline-first.',
};

/// Pages of `docs/` the site does not show.
///
/// `article_todo_simple` walks through `example/todo_simple` line by line
/// — an example that is being removed — and teaches two mistakes the other
/// pages do not; what it has that they lack is noted for the landing page
/// and the quick start instead (review of 2026-09-27, §5).
const excluded = {'article_todo_simple'};

/// One file the sync writes: where, and what.
final class SyncedFile {
  const new(this.name, this.content);

  /// The file name inside `assets/docs/`.
  final String name;

  final String content;
}

/// What a sync found: the files it wrote or would write, and the ones that
/// differ from what is in `assets/docs/`.
final class SyncReport {
  const new({required this.files, required this.stale});

  final List<SyncedFile> files;

  /// Names of files that are missing, different, or no longer wanted.
  final List<String> stale;

  bool get upToDate => stale.isEmpty;
}

/// Syncs [docs] (the repository's `docs/`) into [assets] (the app's
/// `assets/docs/`). With [check] nothing is written; the report says what
/// would have changed.
///
/// Throws a [StateError] for a page that is neither in [sidebar] nor
/// [excluded]: where a new page goes is a decision, not a default.
SyncReport syncDocs({
  required Directory docs,
  required Directory assets,
  bool check = false,
}) {
  final pages = <_Page>[];
  for (final file in docs.listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    if (!name.endsWith('.md')) continue;
    final slug = name.substring(0, name.length - 3);
    if (excluded.contains(slug)) continue;
    final place = sidebar[slug];
    if (place == null) {
      throw StateError(
        'docs/$name is not in the sidebar: add it to `sidebar` in '
        'tool/docs_sync.dart, or to `excluded`.',
      );
    }
    final bytes = file.readAsBytesSync();
    final source = utf8.decode(bytes);
    pages.add(
      _Page(
        slug: slug,
        source: source,
        title: _titleOf(source) ?? slug,
        description: descriptionOf(source, override: descriptions[slug]),
        label: place.label,
        group: place.group,
        position: _sidebarPosition(source),
        hash: sha256.convert(bytes).toString().substring(0, 16),
      ),
    );
  }
  pages.sort((a, b) {
    final byGroup = groups.indexOf(a.group).compareTo(groups.indexOf(b.group));
    if (byGroup != 0) return byGroup;
    final byPosition = a.position.compareTo(b.position);
    return byPosition != 0 ? byPosition : a.slug.compareTo(b.slug);
  });

  final manifest = {
    'generatedFrom': 'docs/',
    'pages': [
      for (final (order, page) in pages.indexed)
        {
          'slug': page.slug,
          'title': page.title,
          'description': page.description,
          'label': page.label,
          'group': page.group,
          'order': order,
          'hash': page.hash,
        },
    ],
  };
  final files = [
    for (final page in pages) SyncedFile('${page.slug}.md', page.source),
    SyncedFile(
      'manifest.json',
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    ),
  ];

  final wanted = {for (final file in files) file.name};
  final existing = assets.existsSync()
      ? [
          for (final file in assets.listSync().whereType<File>())
            file.uri.pathSegments.last,
        ]
      : const <String>[];
  final stale = [
    for (final file in files)
      if (!_same(File('${assets.path}/${file.name}'), file.content)) file.name,
    for (final name in existing)
      if (!wanted.contains(name)) name,
  ]..sort();

  if (!check) {
    assets.createSync(recursive: true);
    for (final file in files) {
      File('${assets.path}/${file.name}').writeAsStringSync(file.content);
    }
    for (final name in existing) {
      if (!wanted.contains(name)) File('${assets.path}/$name').deleteSync();
    }
  }
  return SyncReport(files: files, stale: stale);
}

bool _same(File file, String content) =>
    file.existsSync() && file.readAsStringSync() == content;

/// The page's first `#` heading, outside code blocks.
String? _titleOf(String source) {
  var inFence = false;
  for (final line in const LineSplitter().convert(source)) {
    if (line.trimLeft().startsWith('```')) inFence = !inFence;
    if (!inFence && line.startsWith('# ')) return line.substring(2).trim();
  }
  return null;
}

/// `sidebar_position` from the front matter; a page without one comes
/// after those that have one.
int _sidebarPosition(String source) {
  final value = _frontMatterValue(source, 'sidebar_position');
  return int.tryParse(value ?? '') ?? 1 << 30;
}

/// What a search engine shows under the page's title, at most
/// [maxDescriptionLength] characters ([asDescription]): the front matter's
/// `description:`, else [override], else the first paragraph that says what
/// the page is about.
///
/// A paragraph that ends by introducing what follows — "It manages:" over a
/// list — keeps its sentences before that one; a paragraph that is nothing
/// but such a lead-in ("Run:") is passed over for the next.
String descriptionOf(String source, {String? override}) {
  final own = _frontMatterValue(source, 'description');
  if (own != null && own.isNotEmpty) return asDescription(_unquoted(own));
  if (override != null) return asDescription(override);
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(_withoutFrontMatter(source).split(_lineBreak));
  for (final node in nodes) {
    if (node is! md.Element || node.tag != 'p') continue;
    final sentences = _sentences(_plainText(node));
    while (sentences.isNotEmpty && sentences.last.endsWith(':')) {
      sentences.removeLast();
    }
    if (sentences.isNotEmpty) return asDescription(sentences.join(' '));
  }
  return '';
}

/// The value of [key] in the page's front matter, trimmed; `null` without.
String? _frontMatterValue(String source, String key) {
  final frontMatter = _frontMatter.firstMatch(source)?.group(1);
  if (frontMatter == null) return null;
  return RegExp(
    '^${RegExp.escape(key)}:[ \\t]*(.*?)[ \\t]*\$',
    multiLine: true,
  ).firstMatch(frontMatter)?.group(1);
}

final _frontMatter = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---');

/// [source] without its front matter — as the app renders it.
String _withoutFrontMatter(String source) {
  final match = RegExp(r'^---\r?\n[\s\S]*?\r?\n---[ \t]*(\r?\n|$)')
      .firstMatch(source);
  return match == null ? source : source.substring(match.end);
}

final _lineBreak = RegExp(r'(\r?\n)|(\r)');

/// A YAML scalar written in quotes, without them.
String _unquoted(String value) {
  if (value.length >= 2 &&
      (value.startsWith('"') && value.endsWith('"') ||
          value.startsWith("'") && value.endsWith("'"))) {
    return value.substring(1, value.length - 1);
  }
  return value;
}

/// [node]'s text, a line break (`<br>`) read as a space.
String _plainText(md.Node node) => switch (node) {
  md.Element(tag: 'br') => ' ',
  md.Element(:final children) => [
    for (final child in children ?? const <md.Node>[]) _plainText(child),
  ].join(),
  _ => node.textContent,
};

/// [text]'s sentences: its white space collapsed, cut after a `.`, `!`, `?`
/// or `:` followed by a space.
List<String> _sentences(String text) => [
  for (final sentence
      in text
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim()
          .split(RegExp(r'(?<=[.!?:])\s+')))
    if (sentence.isNotEmpty) sentence,
];

final class _Page {
  const new({
    required this.slug,
    required this.source,
    required this.title,
    required this.description,
    required this.label,
    required this.group,
    required this.position,
    required this.hash,
  });

  final String slug;
  final String source;
  final String title;
  final String description;
  final String label;
  final String group;
  final int position;
  final String hash;
}
