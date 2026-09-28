import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/design/design.dart' show counted;
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:flutter/foundation.dart';

/// The pages, each read and parsed once, for everything that shows or
/// indexes them: the sidebar, a page, the search index, a hit's anchor.
///
/// A read that fails is not remembered, so the next reader tries again.
final class DocsLibrary {
  new(this.source);

  final DocsSource source;

  Future<DocsManifest>? _manifest;
  final _pages = <String, Future<DocPage>>{};

  /// What pages there are, in the sidebar's order.
  Future<DocsManifest> manifest() => _manifest ??= _readManifest();

  /// The list of pages once it has been read, `null` until then: for what
  /// cannot wait for [manifest] — the title of a page in the browser's tab —
  /// and listens for it to arrive instead.
  ValueListenable<DocsManifest?> get loaded => _loaded;
  final _loaded = ValueNotifier<DocsManifest?>(null);

  /// The page [slug], parsed.
  ///
  /// Parsed in a task of its own, after the read: when many pages are read
  /// at once — the docs index, the first time it reads them all — they are
  /// parsed one per task, and the app draws its frames between them, even
  /// from a source that answers at once.
  Future<DocPage> page(String slug) => _pages[slug] ??= _read(slug);

  Future<DocsManifest> _readManifest() async {
    try {
      final manifest = await source.manifest();
      _loaded.value = manifest;
      log(
        LogTopic.docs,
        '${counted(manifest.pages.length, 'page')} listed by '
        '${source.origin}',
      );
      return manifest;
    } on Object catch (error, stackTrace) {
      _manifest = null;
      log(
        LogTopic.docs,
        'The list of pages could not be read from ${source.origin}',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<DocPage> _read(String slug) async {
    try {
      final markdown = await source.read(slug);
      await Future<void>.delayed(Duration.zero);
      final watch = Stopwatch()..start();
      final page = DocPage.parse(slug, markdown);
      log(
        LogTopic.docs,
        'Read $slug: ${counted(page.headings.length, 'heading')}, '
        '${counted(page.text.length, 'character')}, parsed in '
        '${watch.elapsedMilliseconds} ms',
        level: LogLevel.debug,
      );
      return page;
    } on Object catch (error, stackTrace) {
      _pages.remove(slug);
      log(
        LogTopic.docs,
        'The page $slug could not be read',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}
