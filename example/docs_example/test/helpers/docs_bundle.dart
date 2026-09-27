import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The app's `assets/docs/`, read from disk once and served from memory.
///
/// A widget test runs in a fake-async zone where real file reads never
/// complete; this bundle answers synchronously, so a page renders within a
/// pump — the same bytes the app bundles.
final class DocsTestBundle extends CachingAssetBundle {
  DocsTestBundle._(this._files);

  /// Reads every file of `assets/docs/`. Call it in `setUpAll`.
  factory DocsTestBundle.load() => DocsTestBundle._({
    for (final file in Directory('assets/docs').listSync().whereType<File>())
      'assets/docs/${file.uri.pathSegments.last}': file.readAsBytesSync(),
  });

  final Map<String, Uint8List> _files;

  /// The pages' slugs, in the manifest's order.
  List<String> get slugs => [
    for (final page
        in (jsonDecode(utf8.decode(_files['assets/docs/manifest.json']!))
                as Map<String, Object?>)['pages']!
            as List<Object?>)
      (page! as Map<String, Object?>)['slug']! as String,
  ];

  @override
  Future<ByteData> load(String key) {
    final bytes = _files[key];
    if (bytes == null) throw FlutterError('No asset $key in the test bundle');
    return SynchronousFuture(ByteData.sublistView(bytes));
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) {
    final bytes = _files[key];
    if (bytes == null) throw FlutterError('No asset $key in the test bundle');
    return SynchronousFuture(utf8.decode(bytes));
  }
}
