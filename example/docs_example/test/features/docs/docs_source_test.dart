import 'package:docs_example/features/docs/data/docs_source.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../helpers/docs_bundle.dart';

/// Where the pages come from: the app's own bundle, or any server that has
/// the same files.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AssetDocsSource', () {
    test("reads the manifest and every page from the app's bundle", () async {
      // rootBundle: what `pubspec.yaml` declares, as the app ships it — a
      // page missing from the assets list fails here.
      final source = AssetDocsSource();
      final manifest = await source.manifest();
      expect(manifest.pages, hasLength(16));
      expect(manifest.pages.first.slug, 'quick-start');
      for (final entry in manifest.pages) {
        final page = await source.read(entry.slug);
        expect(page, contains('# ${entry.title}'), reason: entry.slug);
      }
    });

    test('a page it does not have is a DocsSourceException', () async {
      final source = AssetDocsSource(bundle: DocsTestBundle.load());
      await expectLater(
        source.read('no-such-page'),
        throwsA(isA<DocsSourceException>()),
      );
    });
  });

  group('HttpDocsSource', () {
    late List<Uri> requested;
    late DocsTestBundle bundle;

    http.Client serving({int status = 200}) => MockClient((request) async {
      requested.add(request.url);
      if (status != 200) return http.Response('', status);
      final name = request.url.pathSegments.last;
      try {
        return http.Response.bytes(
          utf8.encode(await bundle.loadString('assets/docs/$name')),
          200,
        );
      } on FlutterError {
        return http.Response('', 404);
      }
    });

    setUp(() {
      requested = [];
      bundle = DocsTestBundle.load();
    });

    test('reads the same files from a base URL, with or without its '
        'trailing slash', () async {
      final source = HttpDocsSource(
        Uri.parse('https://cdn.test/app/assets/docs'),
        client: serving(),
      );
      expect(source.baseUrl.toString(), 'https://cdn.test/app/assets/docs/');

      final manifest = await source.manifest();
      final page = await source.read('sync-engine');

      expect(manifest.pages, hasLength(16));
      expect(page, contains('# SyncEngine'));
      expect(requested.map((url) => url.toString()), [
        'https://cdn.test/app/assets/docs/manifest.json',
        'https://cdn.test/app/assets/docs/sync-engine.md',
      ]);
    });

    test('an answer other than 200 is a DocsSourceException', () async {
      final source = HttpDocsSource(
        Uri.parse('https://cdn.test/docs/'),
        client: serving(status: 503),
      );
      await expectLater(
        source.read('quick-start'),
        throwsA(
          isA<DocsSourceException>().having(
            (e) => e.message,
            'message',
            contains('503'),
          ),
        ),
      );
    });
  });
}
