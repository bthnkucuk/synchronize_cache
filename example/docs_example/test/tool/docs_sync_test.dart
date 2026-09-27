import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/docs_sync.dart';

/// `tool/sync_docs.dart`: the copies of `docs/*.md` the app bundles, their
/// manifest, and the check CI runs.
void main() {
  late Directory root;
  late Directory docs;
  late Directory assets;

  void page(String slug, String source) =>
      File('${docs.path}/$slug.md').writeAsStringSync(source);

  List<Map<String, Object?>> manifestPages() => [
    for (final page
        in (jsonDecode(File('${assets.path}/manifest.json').readAsStringSync())
                as Map<String, Object?>)['pages']!
            as List<Object?>)
      page! as Map<String, Object?>,
  ];

  setUp(() {
    root = Directory.systemTemp.createTempSync('docs_sync_test');
    docs = Directory('${root.path}/docs')..createSync();
    assets = Directory('${root.path}/assets/docs');
    page('testing', '---\nsidebar_position: 11\n---\n\n# Testing\n');
    page('quick-start', '---\nsidebar_position: 1\n---\n\n# Quick Start\n');
    page('simple-cache', '---\nsidebar_position: 4\n---\n\n# Simple Cache\n');
    page(
      'database-tables',
      '---\nsidebar_position: 2\n---\n\n```md\n# Not the title\n```\n\n'
          '# Database and Tables\n',
    );
    page('comparison', '# vs Alternatives\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('copies the pages and lists them in the sidebar order', () {
    final report = syncDocs(docs: docs, assets: assets);

    expect(report.stale, hasLength(6));
    final pages = manifestPages();
    expect(pages.map((p) => p['slug']), [
      'quick-start',
      'database-tables',
      'simple-cache',
      'testing',
      'comparison',
    ]);
    expect(pages.map((p) => p['order']), [0, 1, 2, 3, 4]);
    expect(pages[1]['title'], 'Database and Tables');
    expect(pages[1]['label'], 'Database & Tables');
    expect(pages[1]['group'], 'Getting Started');
    expect(pages[4]['group'], 'Reference');
    expect(pages.first['hash'], matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(
      File('${assets.path}/testing.md').readAsStringSync(),
      File('${docs.path}/testing.md').readAsStringSync(),
    );
  });

  test('a second run finds the copies up to date', () {
    syncDocs(docs: docs, assets: assets);
    expect(syncDocs(docs: docs, assets: assets, check: true).upToDate, isTrue);
  });

  test('the check finds a changed, a missing and an unwanted copy, and '
      'writes nothing', () {
    syncDocs(docs: docs, assets: assets);
    page('testing', '---\nsidebar_position: 11\n---\n\n# Testing, again\n');
    File('${assets.path}/simple-cache.md').deleteSync();
    File('${assets.path}/old-page.md').writeAsStringSync('# Old\n');

    final report = syncDocs(docs: docs, assets: assets, check: true);

    expect(report.upToDate, isFalse);
    expect(report.stale, [
      'manifest.json',
      'old-page.md',
      'simple-cache.md',
      'testing.md',
    ]);
    expect(
      File('${assets.path}/testing.md').readAsStringSync(),
      contains('# Testing\n'),
    );
    expect(File('${assets.path}/simple-cache.md').existsSync(), isFalse);

    syncDocs(docs: docs, assets: assets);
    expect(File('${assets.path}/old-page.md').existsSync(), isFalse);
    expect(syncDocs(docs: docs, assets: assets, check: true).upToDate, isTrue);
  });

  test('a page with no place in the sidebar is refused; an excluded one is '
      'left out', () {
    page('article_todo_simple', '# An article\n');
    expect(
      syncDocs(docs: docs, assets: assets).files.map((f) => f.name),
      isNot(contains('article_todo_simple.md')),
    );

    page('brand-new', '# Brand new\n');
    expect(
      () => syncDocs(docs: docs, assets: assets, check: true),
      throwsA(isA<StateError>()),
    );
  });

  test("the app's copies are up to date with the repository's docs/", () {
    final report = syncDocs(
      docs: Directory('../../docs'),
      assets: Directory('assets/docs'),
      check: true,
    );
    expect(report.stale, isEmpty, reason: 'run tool/sync_docs.dart');
    expect(report.files, hasLength(17));
  });
}
