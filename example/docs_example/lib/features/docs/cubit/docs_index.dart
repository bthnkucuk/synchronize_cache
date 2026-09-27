import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:diacritic/diacritic.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';

import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';

/// How the docs are indexed and searched: like the demo app's search —
/// dotless `ı` folded for Turkish readers, the long tail of Latin letters
/// through `diacritic` on the query side — with a longer snippet, since a
/// hit in a guide is read in its sentence.
final docsSearchConfig = SearchConfig(
  foldings: const {SearchFolding.turkish},
  queryVariants: (term) => [removeDiacritics(term)],
  snippetTokens: 72,
);

/// Where the docs index is.
enum DocsIndexPhase {
  /// Not started.
  idle,

  /// Bringing the rows up to date with the manifest, and indexing them.
  indexing,

  /// Every page is searchable.
  ready,

  /// The pages or the database could not be read; search is not available.
  failed,
}

/// What the docs index is doing, for a status line.
@immutable
final class DocsIndexState {
  const DocsIndexState({
    this.phase = DocsIndexPhase.idle,
    this.pages = 0,
    this.written = 0,
    this.took,
    this.error,
  });

  final DocsIndexPhase phase;

  /// The pages the manifest lists.
  final int pages;

  /// The pages that were new or changed, and were written and indexed
  /// again; 0 when the index was up to date.
  final int written;

  /// How long bringing the index up to date took.
  final Duration? took;

  /// Why it failed.
  final Object? error;

  @override
  bool operator ==(Object other) =>
      other is DocsIndexState &&
      other.phase == phase &&
      other.pages == pages &&
      other.written == written &&
      other.took == took &&
      other.error == error;

  @override
  int get hashCode => Object.hash(phase, pages, written, took, error);

  @override
  String toString() =>
      'DocsIndexState(${phase.name}, $pages pages, $written written'
      '${took == null ? '' : ', ${took!.inMilliseconds} ms'})';
}

/// The documentation's full-text search: the `docs` table of the device's
/// database, kept equal to the manifest, and a [SearchEngine] over it.
///
/// A row is a page — slug, title, first paragraph, the manifest's hash. The
/// page's body is not a column: the engine asks for it through the
/// registration's `content` callback, which reads it from the [DocsLibrary]
/// — the bundled assets, or wherever an `HttpDocsSource` points. So a page
/// that changed is simply written again with its new hash: the triggers
/// queue it, and the engine reads the new body.
final class DocsIndex extends CubitSignal<DocsIndexState> {
  DocsIndex({
    required this._db,
    required this._library,
    SearchConfig? config,
    DateTime Function()? clock,
  }) : _config = config ?? docsSearchConfig,
       _now = clock ?? DateTime.now,
       super(initialState: const DocsIndexState()) {
    _started.future.ignore();
  }

  /// The kind the pages are indexed as.
  static const kind = 'docs';

  final DeviceDatabase _db;
  final DocsLibrary _library;
  final SearchConfig _config;
  final DateTime Function() _now;
  final _started = Completer<void>();
  StreamSubscription<SearchEvent>? _events;

  late final SearchEngine<DeviceDatabase> _engine = SearchEngine(
    db: _db,
    config: _config,
    tables: [SearchableTable.of(_db.docs, kind: kind, content: _bodyOf)],
  );

  /// Completes once searches can run: the engine is attached, whether or
  /// not its first pass has finished.
  Future<void> get started => _started.future;

  /// Writes what changed in the manifest into the `docs` table, and indexes
  /// it. On a device that indexed these pages before, nothing changed and
  /// this is a read of the manifest and one query.
  Future<void> start() async {
    if (value.phase != DocsIndexPhase.idle) return;
    emit(const DocsIndexState(phase: DocsIndexPhase.indexing));
    final watch = Stopwatch()..start();
    try {
      _events = _engine.events.listen(_log);
      final manifest = await _library.manifest();
      final written = await _writeRows(manifest);
      // The pages belong to nobody: they are indexed under the shared scope
      // and found before anybody signs in.
      await _engine.start();
      if (!_started.isCompleted) _started.complete();
      final stats = await _engine.indexNow();
      _emitReady(
        pages: manifest.pages.length,
        written: written,
        took: watch.elapsed,
      );
      log(
        LogTopic.search,
        'Docs index ready: ${manifest.pages.length} pages, $written written '
        'again, ${stats.indexed} documents indexed, '
        '${stats.contentResolved} bodies read, in '
        '${watch.elapsedMilliseconds} ms',
      );
    } on Object catch (error, stackTrace) {
      if (!_started.isCompleted) _started.completeError(error, stackTrace);
      if (isClosed) return;
      emit(DocsIndexState(phase: DocsIndexPhase.failed, error: error));
      log(
        LogTopic.search,
        'The docs index could not be brought up to date',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _emitReady({
    required int pages,
    required int written,
    required Duration took,
  }) {
    if (isClosed) return;
    emit(
      DocsIndexState(
        phase: DocsIndexPhase.ready,
        pages: pages,
        written: written,
        took: took,
      ),
    );
  }

  /// One search over the pages.
  Future<SearchResults> search(String text, {int limit = 20}) async {
    await started;
    final results = await _engine.search(
      SearchQuery(text: text, kinds: const {kind}, limit: limit),
    );
    _logSearch(results);
    return results;
  }

  /// [query], answered again whenever the index changes — a search that
  /// runs while the first pass is still indexing fills up as it goes.
  Stream<SearchResults> watch(SearchQuery query) async* {
    await started;
    yield* _engine.watch(query).map((results) {
      _logSearch(results);
      return results;
    });
  }

  /// Brings the table to the manifest: a page that is new, or whose hash,
  /// title or place changed, is written — and so queued for indexing by the
  /// engine's triggers; a page the manifest no longer lists is deleted.
  /// Returns how many pages were written.
  Future<int> _writeRows(DocsManifest manifest) async {
    final existing = {
      for (final row in await _db.select(_db.docs).get()) row.slug: row,
    };
    final changed = manifest.pages.where((page) {
      final row = existing[page.slug];
      return row == null ||
          row.hash != page.hash ||
          row.title != page.title ||
          row.position != page.order;
    }).toList();
    // Read before the transaction: a slow source must not hold the
    // database.
    final descriptions = {
      for (final page in changed)
        page.slug: (await _library.page(page.slug)).description,
    };
    final gone = existing.keys.toSet()
      ..removeAll(manifest.pages.map((page) => page.slug));
    await _db.transaction(() async {
      for (final page in changed) {
        await _db
            .into(_db.docs)
            .insertOnConflictUpdate(
              DocsCompanion.insert(
                slug: page.slug,
                title: page.title,
                description: descriptions[page.slug]!,
                position: page.order,
                hash: page.hash,
                updatedAt: _now(),
              ),
            );
      }
      if (gone.isNotEmpty) {
        await (_db.delete(_db.docs)..where((d) => d.slug.isIn(gone))).go();
      }
    });
    if (changed.isNotEmpty || gone.isNotEmpty) {
      log(
        LogTopic.docs,
        '${changed.length} pages new or changed, ${gone.length} gone: '
        '${[...changed.map((p) => p.slug), ...gone].join(', ')}',
      );
    }
    return changed.length;
  }

  /// The body of a page, as the index holds it: the page's plain text.
  ///
  /// A page that could not be downloaded is the network's fault, not the
  /// page's, and is retried for free; a page the source does not have
  /// counts against it.
  Future<String> _bodyOf(DocRow row) async {
    try {
      return (await _library.page(row.slug)).text;
    } on http.ClientException catch (error) {
      throw SearchRetryLater('the page ${row.slug}', cause: error);
    } on TimeoutException catch (error) {
      throw SearchRetryLater('the page ${row.slug}', cause: error);
    }
  }

  void _log(SearchEvent event) {
    switch (event) {
      case IndexingStarted(:final queued):
        log(LogTopic.search, 'Indexing $queued pages');
      case IndexingCompleted(:final stats, :final took):
        log(LogTopic.search, 'Indexed: $stats in ${took.inMilliseconds} ms');
      case DocumentFailedEvent(:final id, :final stage, :final error):
        log(
          LogTopic.search,
          'The page $id could not be indexed (${stage.name})',
          level: LogLevel.warning,
          error: error,
        );
      case IndexingErrorEvent(:final error, :final stackTrace):
        log(
          LogTopic.search,
          'Indexing failed',
          level: LogLevel.error,
          error: error,
          stackTrace: stackTrace,
        );
      case RebuildStarted(:final reason):
        log(LogTopic.search, 'Rebuilding the docs index (${reason.name})');
      default:
        break;
    }
  }

  void _logSearch(SearchResults results) {
    if (results.query.text.trim().isEmpty) return;
    log(
      LogTopic.search,
      'Searched "${results.query.text}": ${results.total} hits in '
      '${results.took.inMicroseconds / 1000} ms'
      '${results.tooShort ? ' (too short to search)' : ''}',
      level: LogLevel.debug,
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    // The subscription stops at once; what its future waits for is the
    // engine's stream cleaning up, and a broadcast stream has nothing to.
    unawaited(_events?.cancel());
    _engine.dispose();
    await super.close();
  }
}
