import 'dart:io';

import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// `web/index.html` and `web/robots.txt`: what a crawler reads before — or
/// without — the app.
void main() {
  group('index.html', () {
    late String html;
    setUpAll(() => html = File('web/index.html').readAsStringSync());

    String unescape(String text) => text
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');

    String? tag(String attribute, String key) {
      final match = RegExp(
        '<meta $attribute="${RegExp.escape(key)}" content="([^"]*)"',
      ).firstMatch(html);
      return match == null ? null : unescape(match.group(1)!);
    }

    test('says in English what the landing page says once the app runs — '
        'the title and the description, for search engines and link '
        'previews alike', () {
      final landing = LandingRoute().seo;
      expect(html, contains('<html lang="en">'));
      final title = RegExp('<title>([^<]*)</title>').firstMatch(html);
      expect(unescape(title!.group(1)!), landing.title);
      expect(tag('name', 'description'), landing.description);
      expect(tag('property', 'og:title'), landing.title);
      expect(tag('property', 'og:description'), landing.description);
      expect(tag('property', 'og:type'), landing.type);
      expect(tag('property', 'og:site_name'), Site.name);
      expect(tag('name', 'twitter:card'), 'summary');
      expect(tag('name', 'twitter:title'), landing.title);
      expect(tag('name', 'twitter:description'), landing.description);
    });

    test("colors the browser's bar with the page's paper, light and dark", () {
      String hex(Color color) =>
          '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
      expect(
        html,
        contains(
          '<meta name="theme-color" content="${hex(AppColors.light.paper)}" '
          'media="(prefers-color-scheme: light)">',
        ),
      );
      expect(
        html,
        contains(
          '<meta name="theme-color" content="${hex(AppColors.dark.paper)}" '
          'media="(prefers-color-scheme: dark)">',
        ),
      );
    });

    test('has no canonical link and no robots tag: every URL of the app is '
        'answered with this file, and they are each page\'s own', () {
      expect(html, isNot(contains('rel="canonical"')));
      expect(html, isNot(contains('name="robots"')));
      expect(html, isNot(contains('og:url')));
    });
  });

  group('robots.txt', () {
    late List<RegExp> disallowed;
    setUpAll(() {
      disallowed = [
        for (final line in File('web/robots.txt').readAsLinesSync())
          if (line.toLowerCase().startsWith('disallow:'))
            _robotsPattern(line.substring('disallow:'.length).trim()),
      ];
    });

    bool allowed(String url) => !disallowed.any((rule) => rule.hasMatch(url));

    test('lets crawlers read the landing page and every page of the docs — '
        'the search engine\'s own page among them', () {
      for (final url in [
        '/',
        '/docs',
        '/docs/quick-start',
        '/docs/search-engine',
        '/docs/sync-engine#users',
        '/design',
      ]) {
        expect(allowed(url), isTrue, reason: url);
      }
    });

    test('keeps them out of the demo, the log and the search', () {
      for (final url in [
        '/app',
        '/app/todos/42',
        '/app/sign-in?next=%2Fapp%2Fnotes',
        '/logs',
        '/logs/clear',
        '/search',
        '/search?q=cursor',
        '/docs/search',
        '/docs/search?q=cursor',
      ]) {
        expect(allowed(url), isFalse, reason: url);
      }
    });
  });

  // QA 2026-09-28 #14: CanvasKit came from www.gstatic.com and Roboto from
  // fonts.gstatic.com — an offline-first demo that cannot start offline.
  group('the web build asks no CDN', () {
    test("flutter_bootstrap.js loads the app's own CanvasKit, next to "
        'main.dart.js, and keeps the default loader\'s parts', () {
      final bootstrap = File('web/flutter_bootstrap.js').readAsStringSync();
      expect(bootstrap, contains('{{flutter_js}}'));
      expect(bootstrap, contains('{{flutter_build_config}}'));
      expect(bootstrap, contains('{{flutter_service_worker_version}}'));
      expect(bootstrap, contains('canvasKitBaseUrl: "canvaskit/"'));
      expect(bootstrap, contains('_flutter.loader.load('));
    });

    test('nothing under web/ names a CDN', () {
      for (final file in Directory('web').listSync(recursive: true)) {
        if (file is! File ||
            !RegExp(r'\.(html|js|json|txt)$').hasMatch(file.path)) {
          continue;
        }
        final text = file.readAsStringSync();
        for (final host in ['gstatic.com', 'googleapis.com', 'unpkg.com']) {
          expect(text, isNot(contains(host)), reason: '${file.path}: $host');
        }
      }
    });

    test('the README builds with --no-web-resources-cdn', () {
      final readme = File('README.md').readAsStringSync();
      expect(
        readme,
        contains('fvm flutter build web --release --no-web-resources-cdn'),
      );
    });
  });
}

/// A `Disallow:` path as RFC 9309 reads it: it matches the start of a
/// path, `*` stands for any characters, and a final `$` for the end.
RegExp _robotsPattern(String path) {
  final anchored = path.endsWith(r'$');
  final body = anchored ? path.substring(0, path.length - 1) : path;
  final pattern = body.split('*').map(RegExp.escape).join('.*');
  return RegExp('^$pattern${anchored ? r'$' : ''}');
}
