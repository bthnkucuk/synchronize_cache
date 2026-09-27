import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';

/// The pages, each read and parsed once, for everything that shows or
/// indexes them: the sidebar, a page, the search index, a hit's anchor.
///
/// A read that fails is not remembered, so the next reader tries again.
final class DocsLibrary {
  DocsLibrary(this.source);

  final DocsSource source;

  Future<DocsManifest>? _manifest;
  final _pages = <String, Future<DocPage>>{};

  /// What pages there are, in the sidebar's order.
  Future<DocsManifest> manifest() => _manifest ??= _readManifest();

  /// The page [slug], parsed.
  Future<DocPage> page(String slug) => _pages[slug] ??= _read(slug);

  Future<DocsManifest> _readManifest() async {
    try {
      final manifest = await source.manifest();
      log(
        LogTopic.docs,
        '${manifest.pages.length} pages listed by ${source.origin}',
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
      final watch = Stopwatch()..start();
      final page = DocPage.parse(slug, await source.read(slug));
      log(
        LogTopic.docs,
        'Read $slug: ${page.headings.length} headings, '
        '${page.text.length} characters, ${watch.elapsedMilliseconds} ms',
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
