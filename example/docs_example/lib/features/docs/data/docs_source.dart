import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'package:docs_example/features/docs/model/docs_manifest.dart';

export 'package:docs_example/features/docs/model/docs_manifest.dart';

/// Where the pages come from: the manifest, and each page's markdown.
///
/// The app reads the copies bundled with it ([AssetDocsSource]). The same
/// files can be served from anywhere — a CDN, raw GitHub, the app's own
/// origin — and read from there ([HttpDocsSource]): a device then downloads
/// the pages and indexes them itself, which is what the search engine's
/// `content` callback is for.
abstract interface class DocsSource {
  /// What pages there are, in the sidebar's order.
  Future<DocsManifest> manifest();

  /// The markdown of [slug], as the repository's `docs/<slug>.md` has it.
  Future<String> read(String slug);

  /// Where the pages come from, for the log.
  String get origin;
}

/// A page the source does not have, or could not deliver.
final class DocsSourceException implements Exception {
  const DocsSourceException(this.message);

  final String message;

  @override
  String toString() => 'DocsSourceException: $message';
}

/// The pages bundled with the app: `assets/docs/`, as `tool/sync_docs.dart`
/// copied them.
final class AssetDocsSource implements DocsSource {
  AssetDocsSource({AssetBundle? bundle, this.directory = 'assets/docs'})
    : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;

  /// Where the copies are in the bundle.
  final String directory;

  @override
  String get origin => 'the app bundle ($directory)';

  @override
  Future<DocsManifest> manifest() async => DocsManifest.fromJson(
    jsonDecode(await _bundle.loadString('$directory/manifest.json'))
        as Map<String, Object?>,
  );

  @override
  Future<String> read(String slug) async {
    try {
      return await _bundle.loadString('$directory/$slug.md', cache: false);
    } on FlutterError catch (error) {
      throw DocsSourceException('No page "$slug" in $origin: $error');
    }
  }
}

/// The pages served over HTTP from [baseUrl] — `manifest.json` and
/// `<slug>.md` next to each other, the layout `assets/docs/` has.
///
/// `https://raw.githubusercontent.com/<owner>/<repo>/<branch>/example/docs_example/assets/docs/`
/// works as it is, and so does the web build's own
/// `assets/assets/docs/`. A request that fails throws: the caller decides
/// whether that is worth a retry (the docs index retries it for free).
final class HttpDocsSource implements DocsSource {
  HttpDocsSource(
    Uri baseUrl, {
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : baseUrl = baseUrl.path.endsWith('/')
           ? baseUrl
           : baseUrl.replace(path: '${baseUrl.path}/'),
       _client = client ?? http.Client();

  /// The directory the files are in; always ends with `/`.
  final Uri baseUrl;

  /// How long one request may take.
  final Duration timeout;

  final http.Client _client;

  @override
  String get origin => '$baseUrl';

  @override
  Future<DocsManifest> manifest() async => DocsManifest.fromJson(
    jsonDecode(await _get('manifest.json')) as Map<String, Object?>,
  );

  @override
  Future<String> read(String slug) => _get('$slug.md');

  Future<String> _get(String file) async {
    final url = baseUrl.resolve(file);
    final response = await _client.get(url).timeout(timeout);
    if (response.statusCode != 200) {
      throw DocsSourceException('GET $url answered ${response.statusCode}');
    }
    return utf8.decode(response.bodyBytes);
  }

  void close() => _client.close();
}
