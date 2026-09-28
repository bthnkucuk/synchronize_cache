import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:docs_example/core/seo/platform_meta_sink.dart';
import 'package:flutter_test/flutter_test.dart';

/// `headTags`: the tags a page's meta sets in the document's head — what
/// the browser's sink writes, tag by tag.
void main() {
  final base = Uri.parse('https://example.org/');

  Map<String, String?> tags(SeoMeta meta, {Uri? at}) => {
    for (final tag in headTags(meta, base: at ?? base))
      '${tag.kind.name} ${tag.key}': tag.value,
  };

  test('a page sets its description, Open Graph and Twitter tags, its '
      'canonical URL — and removes what it does not have', () {
    final meta = SeoMeta(
      title: 'Quick Start · offline_first_sync_drift',
      description: 'Install it.',
      type: 'article',
      canonical: Uri(path: '/docs/quick-start'),
    );
    expect(tags(meta), {
      'metaName description': 'Install it.',
      'metaName keywords': null,
      'metaName robots': null,
      'link canonical': 'https://example.org/docs/quick-start',
      'metaProperty og:title': 'Quick Start · offline_first_sync_drift',
      'metaProperty og:description': 'Install it.',
      'metaProperty og:type': 'article',
      'metaProperty og:url': 'https://example.org/docs/quick-start',
      'metaProperty og:image': null,
      'metaName twitter:title': 'Quick Start · offline_first_sync_drift',
      'metaName twitter:description': 'Install it.',
      'metaName twitter:image': null,
    });
  });

  test('a page that is not one says noindex, and has no canonical URL', () {
    const meta = SeoMeta(
      title: 'Page not found · offline_first_sync_drift',
      description: 'Nothing lives at /nowhere.',
      robots: 'noindex',
    );
    final written = tags(meta);
    expect(written['metaName robots'], 'noindex');
    expect(written['link canonical'], isNull);
    expect(written['metaProperty og:url'], isNull);
  });

  test("a site served under a sub-path names its pages there — the base's "
      'path is kept, whatever the page path starts with', () {
    final meta = SeoMeta(
      title: 't',
      description: 'd',
      image: '/icons/card.png',
      canonical: Uri(path: '/docs/testing'),
    );
    final written = tags(
      meta,
      at: Uri.parse('https://example.org/synchronize_cache/'),
    );
    expect(
      written['link canonical'],
      'https://example.org/synchronize_cache/docs/testing',
    );
    expect(
      written['metaProperty og:image'],
      'https://example.org/synchronize_cache/icons/card.png',
    );
    expect(
      tags(
        SeoMeta(
          title: 't',
          description: 'd',
          canonical: Uri(path: '/'),
        ),
        at: Uri.parse('https://example.org/synchronize_cache/'),
      )['link canonical'],
      'https://example.org/synchronize_cache/',
    );
  });

  test('an absolute image URL is kept as it is', () {
    const meta = SeoMeta(
      title: 't',
      description: 'd',
      image: 'https://cdn.example.org/card.png',
    );
    expect(
      tags(meta)['metaName twitter:image'],
      'https://cdn.example.org/card.png',
    );
  });

  test('a tag is found by its own name: name, property, rel', () {
    expect(
      const HeadTag(.metaName, 'description', 'd').selector,
      'meta[name="description"]',
    );
    expect(
      const HeadTag(.metaProperty, 'og:title', 't').selector,
      'meta[property="og:title"]',
    );
    expect(
      const HeadTag(.link, 'canonical', null).selector,
      'link[rel="canonical"]',
    );
  });

  test('off the web there is no document: the sink writes nothing', () {
    expect(platformMetaSink(), isA<NoopMetaSink>());
    const NoopMetaSink().write(const SeoMeta(title: 't', description: 'd'));
  });
}
