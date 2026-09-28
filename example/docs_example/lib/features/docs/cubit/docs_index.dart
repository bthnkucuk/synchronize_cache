import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:diacritic/diacritic.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:docs_example/design/design.dart' show counted;
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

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
  const new({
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
/// database, kept equal to the manifest, and indexed by the device's
/// [SearchEngine] ([DeviceSearch]), which indexes the app's log as well.
///
/// A row is a page — slug, title, first paragraph, the manifest's hash. The
/// page's body is not a column: the engine asks for it through the
/// registration's `content` callback ([searchTable]), which reads it from
/// the [DocsLibrary] — the bundled assets, or wherever an `HttpDocsSource`
/// points. So a page that changed is simply written again with its new
/// hash: the triggers queue it, and the engine reads the new body.
final class DocsIndex extends CubitSignal<DocsIndexState> {
  /// Given no [search], the index has an engine of its own, over the pages
  /// alone — a test of the docs, which knows nothing of the log.
  new({
    required this._db,
    required this._library,
    DeviceSearch? search,
    SearchConfig? config,
    DateTime Function()? clock,
  }) : _ownsSearch = search == null,
       _now = clock ?? DateTime.now,
       super(
         initialState: const DocsIndexState(),
         options: const SignalOptions(name: 'DocsIndex'),
       ) {
    _search =
        search ??
        DeviceSearch(
          db: _db,
          tables: [searchTable(_db, _library)],
          config: config ?? docsSearchConfig,
        );
    _started.future.ignore();
  }

  /// The kind the pages are indexed as.
  static const kind = 'docs';

  /// How the pages are registered with the device's search engine: a row
  /// of `docs` per page, its body read through the `content` callback from
  /// [library].
  static SearchSource searchTable(DeviceDatabase db, DocsLibrary library) =>
      SearchableTable.of(
        db.docs,
        kind: kind,
        content: (row) => _bodyOf(library, row),
      );

  final DeviceDatabase _db;
  final DocsLibrary _library;
  final DateTime Function() _now;
  final bool _ownsSearch;
  late final DeviceSearch _search;
  final _started = Completer<void>();
  StreamSubscription<SearchEvent>? _events;

  /// The errors of the engine already in the log: one line each, not one
  /// per pass that meets them again.
  final _reportedErrors = <String>{};

  SearchEngine<DeviceDatabase> get _engine => _search.engine;

  /// Completes once searches can run: the engine is attached, whether or
  /// not its first pass has finished.
  Future<void> get started => _started.future;

  /// Writes what changed in the manifest into the `docs` table, and indexes
  /// it. On a device that indexed these pages before, nothing changed and
  /// this is a read of the manifest and one query.
  Future<void> start() async {
    if (isClosed || value.phase != DocsIndexPhase.idle) return;
    emit(const DocsIndexState(phase: DocsIndexPhase.indexing));
    final watch = Stopwatch()..start();
    try {
      _events = _engine.events.listen(_log);
      final manifest = await _library.manifest();
      final written = await _writeRows(manifest);
      // The pages belong to nobody: they are indexed under the shared scope
      // and found before anybody signs in. The engine is the device's; it
      // may be started already.
      await _search.start();
      if (!_started.isCompleted) _started.complete();
      final stats = await _engine.indexNow();
      _emitReady(
        pages: manifest.pages.length,
        written: written,
        took: watch.elapsed,
      );
      log(
        LogTopic.search,
        'Docs index ready: ${counted(manifest.pages.length, 'page')}, '
        '$written written again, '
        '${counted(stats.indexed, 'document')} indexed, '
        '${counted(stats.contentResolved, 'body', many: 'bodies')} read, in '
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
        '${counted(changed.length, 'page')} new or changed, '
        '${gone.length} gone: '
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
  static Future<String> _bodyOf(DocsLibrary library, DocRow row) async {
    try {
      return (await library.page(row.slug)).text;
    } on http.ClientException catch (error) {
      throw SearchRetryLater('the page ${row.slug}', cause: error);
    } on TimeoutException catch (error) {
      throw SearchRetryLater('the page ${row.slug}', cause: error);
    }
  }

  /// What the engine says about the pages, in the log.
  ///
  /// Not its passes: the engine indexes the log as well, and says nothing
  /// of which kinds a pass was about. A line about a pass that indexed log
  /// lines would be a log line, indexed by the next pass — which would say
  /// so again. The docs' own pass is summed up by [start]. For the same
  /// reason a failure of the engine is written once, however many passes
  /// meet it, and a log line that cannot be indexed is not written at all.
  void _log(SearchEvent event) {
    switch (event) {
      case DocumentFailedEvent(
            :final kind,
            :final id,
            :final stage,
            :final error,
          )
          when kind == DocsIndex.kind:
        log(
          LogTopic.search,
          'The page $id could not be indexed (${stage.name})',
          level: LogLevel.warning,
          error: error,
        );
      case IndexingErrorEvent(:final error, :final stackTrace)
          when _reportedErrors.add('$error'):
        log(
          LogTopic.search,
          'Indexing failed',
          level: LogLevel.error,
          error: error,
          stackTrace: stackTrace,
        );
      case RebuildStarted(:final reason, :final kinds)
          when kinds.contains(DocsIndex.kind):
        log(LogTopic.search, 'Rebuilding the docs index (${reason.name})');
      default:
        break;
    }
  }

  void _logSearch(SearchResults results) {
    if (results.query.text.trim().isEmpty) return;
    log(
      LogTopic.search,
      'Searched "${results.query.text}": ${counted(results.total, 'hit')} in '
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
    if (_ownsSearch) _search.dispose();
    await super.close();
  }
}
