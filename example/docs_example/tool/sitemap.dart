/// Writes the web build's `sitemap.xml` — the pages a search engine should
/// list: the landing page, the docs' index and every page of the docs, as
/// `assets/docs/manifest.json` lists them — and names it in the build's
/// `robots.txt`.
///
/// A sitemap lists absolute URLs, and only the host knows its own: pass the
/// URL the site is served at, with its sub-path when it has one (the one it
/// was built with, `--base-href /sub/`).
///
/// ```sh
/// fvm flutter build web --release --no-web-resources-cdn
/// fvm dart run tool/sitemap.dart --origin https://example.org/
/// fvm dart run tool/sitemap.dart --origin https://example.org/sub/ --dir build/web
/// ```
///
/// A crawler reads `robots.txt` only at the host's root: under a sub-path,
/// submit the sitemap's URL to the search engine instead.
library;

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final origin = _option(args, 'origin');
  final base = origin == null ? null : Uri.tryParse(origin);
  if (base == null || !base.isScheme('https') && !base.isScheme('http')) {
    stderr.writeln(
      'Where is the site served? '
      'fvm dart run tool/sitemap.dart --origin https://example.org/',
    );
    exitCode = 64;
    return;
  }
  final directory = _option(args, 'dir') ?? 'build/web';
  if (!File('$directory/index.html').existsSync()) {
    stderr.writeln(
      'No $directory/index.html: build first (fvm flutter build web --no-web-resources-cdn).',
    );
    exitCode = 1;
    return;
  }
  final manifest = jsonDecode(
    File('assets/docs/manifest.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final paths = sitemapPaths(manifest);
  final site = siteBase(base);
  File('$directory/sitemap.xml').writeAsStringSync(sitemapXml(site, paths));
  final robots = File('$directory/robots.txt');
  robots.writeAsStringSync(
    robotsWithSitemap(
      robots.existsSync() ? robots.readAsStringSync() : '',
      site.resolve('sitemap.xml'),
    ),
  );
  stdout.writeln(
    'Wrote $directory/sitemap.xml (${paths.length} pages at $site) and its '
    'line in $directory/robots.txt.',
  );
}

/// [origin] as the base of the site's URLs: with a trailing `/`, so a page
/// resolves inside its sub-path, and without a query or a fragment.
Uri siteBase(Uri origin) => origin.replace(
  path: origin.path.endsWith('/') ? origin.path : '${origin.path}/',
  query: null,
  fragment: null,
);

/// The paths of the app a search engine should list, from the docs'
/// [manifest] (`assets/docs/manifest.json`): the landing page, the docs'
/// index, and every page in the sidebar's order. The demo, the log and the
/// search are not pages to list (`web/robots.txt`).
List<String> sitemapPaths(Map<String, Object?> manifest) => [
  '/',
  '/docs',
  for (final page in manifest['pages']! as List<Object?>)
    '/docs/${(page! as Map<String, Object?>)['slug']! as String}',
];

/// `sitemap.xml` listing [paths] of the site whose base is [base].
String sitemapXml(Uri base, Iterable<String> paths) {
  const escape = HtmlEscape(HtmlEscapeMode.element);
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">');
  for (final path in paths) {
    final url = base.resolve(path.startsWith('/') ? path.substring(1) : path);
    out.writeln('  <url><loc>${escape.convert('$url')}</loc></url>');
  }
  out.writeln('</urlset>');
  return out.toString();
}

/// [robots] with one `Sitemap:` line, naming [sitemap] — in place of the
/// one it had.
String robotsWithSitemap(String robots, Uri sitemap) {
  final lines = [
    for (final line in const LineSplitter().convert(robots))
      if (!line.toLowerCase().startsWith('sitemap:')) line,
  ];
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return [
    ...lines,
    if (lines.isNotEmpty) '',
    'Sitemap: $sitemap',
    '',
  ].join('\n');
}

String? _option(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
    if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
  }
  return null;
}
