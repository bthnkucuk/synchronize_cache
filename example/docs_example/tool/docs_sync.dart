/// Copies the repository's `docs/*.md` into the app's `assets/docs/` and
/// writes the manifest the app reads them by — or, with `check`, says
/// whether the copies are stale without touching them.
///
/// `sync_docs.dart` is the command; this is the library its test runs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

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

/// Pages of `docs/` the site does not show.
///
/// `article_todo_simple` walks through `example/todo_simple` line by line
/// — an example that is being removed — and teaches two mistakes the other
/// pages do not; what it has that they lack is noted for the landing page
/// and the quick start instead (review of 2026-09-27, §5).
const excluded = {'article_todo_simple'};

/// One file the sync writes: where, and what.
final class SyncedFile {
  const SyncedFile(this.name, this.content);

  /// The file name inside `assets/docs/`.
  final String name;

  final String content;
}

/// What a sync found: the files it wrote or would write, and the ones that
/// differ from what is in `assets/docs/`.
final class SyncReport {
  const SyncReport({required this.files, required this.stale});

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
  final frontMatter = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---')
      .firstMatch(source)
      ?.group(1);
  final value = frontMatter == null
      ? null
      : RegExp(
          r'^sidebar_position:\s*(\d+)\s*$',
          multiLine: true,
        ).firstMatch(frontMatter)?.group(1);
  return value == null ? 1 << 30 : int.parse(value);
}

final class _Page {
  const _Page({
    required this.slug,
    required this.source,
    required this.title,
    required this.label,
    required this.group,
    required this.position,
    required this.hash,
  });

  final String slug;
  final String source;
  final String title;
  final String label;
  final String group;
  final int position;
  final String hash;
}
