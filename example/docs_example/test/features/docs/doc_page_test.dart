import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_link.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

import '../../helpers/docs_bundle.dart';

/// A page as the app reads it: the anchors of its headings, its title and
/// first paragraph, the section a snippet is in — and the links between the
/// real pages, every one of which must land on a heading that exists.
void main() {
  late DocsManifest manifest;
  late Map<String, DocPage> pages;

  setUpAll(() async {
    final source = AssetDocsSource(bundle: DocsTestBundle.load());
    manifest = await source.manifest();
    pages = {
      for (final entry in manifest.pages)
        entry.slug: DocPage.parse(entry.slug, await source.read(entry.slug)),
    };
  });

  group('anchors', () {
    test('are made the way GitHub makes them', () {
      expect(HeadingSlugger.slugOf('SyncOutbox'), 'syncoutbox');
      expect(
        HeadingSlugger.slugOf('Outbox indexes (0.2.1)'),
        'outbox-indexes-021',
      );
      expect(
        HeadingSlugger.slugOf(
          'Failed operations: the retry budget and stuck operations',
        ),
        'failed-operations-the-retry-budget-and-stuck-operations',
      );
      expect(
        HeadingSlugger.slugOf('2. "SyncOutbox table not found" / "x"'),
        '2-syncoutbox-table-not-found--x',
      );
      expect(HeadingSlugger.slugOf('Çözüm & Öneri'), 'çözüm--öneri');
      expect(HeadingSlugger.slugOf('snake_case `code`'), 'snake_case-code');
    });

    test('of a heading that repeats are numbered', () {
      final slugger = HeadingSlugger();
      expect(
        [for (var i = 0; i < 3; i++) slugger.slug('Usage')],
        ['usage', 'usage-1', 'usage-2'],
      );
    });

    test('the pages link to are on them', () {
      Iterable<String> anchorsOf(String slug) =>
          pages[slug]!.headings.map((h) => h.anchor);
      expect(anchorsOf('migration'), contains('outbox-indexes-021'));
      expect(anchorsOf('database-tables'), contains('syncoutbox'));
      expect(
        anchorsOf('sync-engine'),
        contains('failed-operations-the-retry-budget-and-stuck-operations'),
      );
    });
  });

  group('a page', () {
    final page = DocPage.parse(
      'example',
      '---\nsidebar_position: 3\n---\n\n# The title\n\nThe *first* '
          'paragraph.\n\n## First part\n\nAlpha beta gamma.\n\n### Detail\n\n'
          'Delta.\n\n## Second part\n\n| a | b |\n|---|---|\n| one | two |\n',
    );

    test('loses its front matter and keeps its title and first paragraph', () {
      expect(page.markdown, isNot(contains('sidebar_position')));
      expect(page.title, 'The title');
      expect(page.description, 'The first paragraph.');
      expect(page.headings.map((h) => (h.level, h.anchor)), [
        (1, 'the-title'),
        (2, 'first-part'),
        (3, 'detail'),
        (2, 'second-part'),
      ]);
      expect(page.outline.map((h) => h.anchor), [
        'first-part',
        'detail',
        'second-part',
      ]);
    });

    test('knows the section a snippet was cut from', () {
      expect(page.anchorOfSnippet('…beta gamma'), 'first-part');
      expect(page.anchorOfSnippet('Delta.'), 'detail');
      // Table cells are words apart, not run together.
      expect(page.anchorOfSnippet('one two'), 'second-part');
      // Above the first section: the page itself.
      expect(page.anchorOfSnippet('The first paragraph.'), isNull);
      expect(page.anchorOfSnippet('not on the page'), isNull);
    });
  });

  test('every link between the pages leads to a page and a heading that '
      'exist', () {
    var checked = 0;
    for (final page in pages.values) {
      for (final href in _links(page.markdown)) {
        final link = DocLink.resolve(href, from: page.slug, manifest: manifest);
        final (slug, anchor) = switch (link) {
          InPageLink(:final anchor) => (page.slug, anchor),
          PageLink(:final slug, :final anchor) => (slug, anchor),
          ExternalLink() => (null, null),
        };
        if (slug == null) continue;
        checked++;
        expect(pages[slug], isNotNull, reason: '${page.slug}: $href');
        if (anchor != null) {
          expect(
            pages[slug]!.headings.map((h) => h.anchor),
            contains(anchor),
            reason: '${page.slug}: $href',
          );
        }
      }
    }
    expect(checked, greaterThan(10));
  });

  group('a link', () {
    DocLink resolve(String href, {String from = 'migration'}) =>
        DocLink.resolve(href, from: from, manifest: manifest);

    test('to another page becomes its route, with the anchor', () {
      expect(resolve('./simple-cache.md'), const PageLink('simple-cache'));
      expect(
        resolve('database-tables.md#syncoutbox'),
        const PageLink('database-tables', anchor: 'syncoutbox'),
      );
      // The old VitePress site's routes still lead to the page.
      expect(
        resolve('/guide/offline_first_sync_drift_workspace/sync-engine#users'),
        const PageLink('sync-engine', anchor: 'users'),
      );
    });

    test('to a heading of the same page stays on it', () {
      expect(
        resolve('#outbox-indexes-021'),
        const InPageLink('outbox-indexes-021'),
      );
    });

    test('to anything else opens outside the docs', () {
      expect(
        resolve('https://pub.dev/packages/drift'),
        ExternalLink(Uri.parse('https://pub.dev/packages/drift')),
      );
      expect(
        resolve('../packages/search_engine/README.md'),
        ExternalLink(
          Uri.parse(
            '${DocLink.repositoryBlob}packages/search_engine/README.md',
          ),
        ),
      );
      expect(
        resolve('/api/package-search_engine_search_engine/SearchEngine-class'),
        ExternalLink(
          Uri.parse(
            'https://pub.dev/documentation/search_engine/latest/'
            'search_engine/search_engine-library.html',
          ),
        ),
      );
    });
  });
}

/// Every link target of [markdown], as the renderer sees them.
Iterable<String> _links(String markdown) sync* {
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(markdown.split(DocPage.lineBreak));
  final pending = [...nodes];
  while (pending.isNotEmpty) {
    final node = pending.removeLast();
    if (node is! md.Element) continue;
    final href = node.attributes['href'];
    if (node.tag == 'a' && href != null) yield href;
    pending.addAll(node.children ?? const []);
  }
}
