import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/sitemap.dart';

/// `tool/sitemap.dart`: the pages a search engine should list, as absolute
/// URLs of wherever the site is served, and the line of `robots.txt` that
/// names the sitemap.
void main() {
  final manifest = {
    'pages': [
      {'slug': 'quick-start'},
      {'slug': 'search-engine'},
    ],
  };

  test('lists the landing page, the docs and each of their pages — nothing '
      'of the demo, the log or the search', () {
    expect(sitemapPaths(manifest), [
      '/',
      '/docs',
      '/docs/quick-start',
      '/docs/search-engine',
    ]);
  });

  test('writes absolute URLs, inside the sub-path the site is served '
      'under', () {
    final xml = sitemapXml(
      siteBase(Uri.parse('https://example.org/synchronize_cache')),
      sitemapPaths(manifest),
    );
    expect(xml, startsWith('<?xml version="1.0" encoding="UTF-8"?>\n'));
    expect(
      xml,
      contains('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'),
    );
    expect(RegExp('<loc>([^<]*)</loc>').allMatches(xml).map((m) => m[1]), [
      'https://example.org/synchronize_cache/',
      'https://example.org/synchronize_cache/docs',
      'https://example.org/synchronize_cache/docs/quick-start',
      'https://example.org/synchronize_cache/docs/search-engine',
    ]);
  });

  test("escapes what XML would read as markup", () {
    final xml = sitemapXml(Uri.parse('https://example.org/'), ['/a&b']);
    expect(xml, contains('<loc>https://example.org/a&amp;b</loc>'));
  });

  test("names the sitemap in robots.txt once, in place of the line it "
      'had', () {
    final sitemap = Uri.parse('https://example.org/sitemap.xml');
    const robots = 'User-agent: *\nDisallow: /app\n';
    final once = robotsWithSitemap(robots, sitemap);
    expect(
      once,
      'User-agent: *\nDisallow: /app\n\nSitemap: https://example.org/sitemap.xml\n',
    );
    final moved = robotsWithSitemap(
      once,
      Uri.parse('https://example.com/sitemap.xml'),
    );
    expect('Sitemap:'.allMatches(moved), hasLength(1));
    expect(moved, endsWith('Sitemap: https://example.com/sitemap.xml\n'));
    expect(robotsWithSitemap('', sitemap), 'Sitemap: $sitemap\n');
  });

  test("the app's own manifest: every page of its docs is listed", () {
    final own = jsonDecode(
      File('assets/docs/manifest.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final paths = sitemapPaths(own);
    expect(paths, hasLength((own['pages']! as List).length + 2));
    expect(paths, contains('/docs/quick-start'));
  });
}
