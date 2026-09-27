import 'dart:async';

import 'package:diacritic/diacritic.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/search/data/attachment_text.dart';
import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';

/// How the demo indexes, and what a query may look like — the docs' search
/// (`docsSearchConfig`) without its longer snippets.
///
/// The index folds accents by itself, so `sehir` already finds `şehir` and
/// the stored text keeps its glyphs. Two things are left for the app:
/// [SearchFolding.turkish] for dotless `ı`, which Unicode does not call a
/// variant of anything, and [SearchConfig.queryVariants] for the long tail
/// of Latin letters, through `diacritic` — applied to what the user typed,
/// never to what is stored. [SearchConfig.isTransient] says which failures
/// of an attachment download are the conditions' fault rather than the
/// note's, and must not cost it a retry.
final appSearchConfig = SearchConfig(
  foldings: const {SearchFolding.turkish},
  queryVariants: (term) => [removeDiacritics(term)],
  isTransient: isTransientAttachmentFailure,
);

/// The signed-in user's search index: one [SearchEngine] over their
/// database, started and stopped with the session.
///
/// What the demo puts into the index, and where the text comes from:
/// - `todos`, the bare table — everything it needs is declared next to its
///   columns (`Searchable`);
/// - `notes`, wrapped: part of what should be found is not in the row. The
///   text behind `attachment_url` is downloaded with the user's token
///   ([attachmentText]); the title is searchable first, the attachment text
///   when it arrives;
/// - the Search lab's kinds, the same two shapes without any sync:
///   `articles` keep their text in child rows (`content` + `dependsOn`),
///   `quotes` and `messages` are plain columns — and `messages` have a
///   channel, their scope: `/app/search` narrows to channels with
///   [scopesOf].
///
/// Nothing here calls "index this": SQLite triggers put every write into the
/// engine's queue, whoever made it — this device, a pull from another one,
/// a conflict resolution.
final class AppSearch {
  /// [client] downloads the attachments behind the notes: the session's,
  /// which carries the user's token — an attachment is as private as its
  /// note. Without one, a client of its own, closed by [dispose].
  new(this._db, {http.Client? client, SearchConfig? config})
    : _client = client ?? http.Client(),
      _ownsClient = client == null,
      _config = config ?? appSearchConfig {
    _events = _engine.events.listen(_log);
  }

  /// The kinds the demo indexes.
  static const kinds = {'todos', 'notes', ...labKinds};

  final AppDatabase _db;
  final http.Client _client;
  final bool _ownsClient;
  final SearchConfig _config;
  late final StreamSubscription<SearchEvent> _events;

  late final SearchEngine<AppDatabase> _engine = SearchEngine<AppDatabase>(
    db: _db,
    config: _config,
    tables: [
      _db.todos,
      SearchableTable.of(
        _db.notes,
        content: (Note note) => attachmentText(note, client: _client),
      ),
      SearchableTable.of(
        _db.articles,
        content: (Article article) => articleText(_db, article),
        dependsOn: [
          SearchDependency(
            _db.articleSections,
            parentId: _db.articleSections.articleId,
          ),
        ],
      ),
      _db.quotes,
      _db.messages,
    ],
  );

  /// One search, grouped per kind with the number of matches of each.
  Future<SearchResults> search(SearchQuery query) => _engine.search(query);

  /// [query], answered again whenever the index changes.
  Stream<SearchResults> watch(SearchQuery query) => _engine.watch(query);

  /// Search as the user types: the debounce, dropping the answers of queries
  /// the user has typed past, and the empty field are all in here. [scopes]
  /// narrows it to the channels picked; a kind without channels has none.
  Stream<SearchResults> results(
    Stream<String> input, {
    Set<String>? kinds,
    Set<String>? scopes,
    SearchSort sort = SearchSort.relevance,
  }) => _engine.results(input, kinds: kinds, scopes: scopes, sort: sort);

  /// The channels of [kind] — its `SearchText.scope` values — the index
  /// holds documents in, sorted: what the chips on the search screen are
  /// built from, and what a typed `#tag` may name. The data is the list.
  Future<List<String>> scopesOf(String kind) => _engine.scopesOf(kind);

  /// [scopesOf], and a new list whenever indexing changes it.
  Stream<List<String>> watchScopesOf(String kind) =>
      _engine.watchScopesOf(kind);

  /// The row behind a hit, so tapping one can open it.
  Future<Row?> rowOf<Row>(SearchHit hit) => _engine.rowOf<Row>(hit);

  /// What the engine is doing: progress, documents per second, and why a
  /// document could not be indexed.
  Stream<SearchEvent> get events => _engine.events;

  /// The last rebuild the engine decided on, or `null`.
  RebuildStarted? get lastRebuild => _engine.lastRebuild;

  /// How far the index is — the status line under the search box.
  Stream<IndexState> watchIndexState() => _engine.watchIndexState();

  /// How long the engine waits after a write before indexing, so a burst of
  /// writes becomes one pass.
  Duration get debounce => _config.indexDebounce;

  /// Installs the triggers, queues whatever was never indexed, and starts
  /// indexing [userId]'s rows in the background — without waiting for the
  /// index to be complete ([indexNow] does).
  ///
  /// `todos` and `notes` carry a `user_id`, so their documents are filed
  /// under the user they belong to; the lab's kinds have no owner column and
  /// are indexed as shared — which, in a database of one user, is still
  /// that user's.
  Future<void> start({required String userId}) => _engine.start(userId: userId);

  /// Detaches from the user after the pass under way has finished: nothing
  /// is written to the database after this returns.
  Future<void> stop() => _engine.stop();

  /// Indexes everything that is due, and says what it did.
  Future<IndexStats> indexNow() => _engine.indexNow();

  /// Runs [body] with indexing paused — a bulk insert indexes once at the
  /// end instead of after every batch.
  Future<T> withoutIndexing<T>(Future<T> Function() body) =>
      _engine.withoutIndexing(body);

  /// Builds the documents again from the rows, beside the live index: a
  /// search keeps answering while this runs.
  Future<IndexStats> rebuild({Set<String>? kinds}) =>
      _engine.rebuild(kinds: kinds);

  /// Merges each kind's index into one b-tree — the fastest searches, at the
  /// price of blocking writes while it runs.
  Future<void> optimize({Set<String>? kinds}) => _engine.optimize(kinds: kinds);

  /// Checks the index and rebuilds the kinds SQLite reports as damaged.
  Future<Set<String>> verify({Set<String>? kinds}) =>
      _engine.verify(kinds: kinds);

  /// The documents the engine gave up on, with what went wrong.
  Future<List<StuckDocument>> stuckDocuments() => _engine.getStuckDocuments();

  /// Gives every stuck document a fresh budget and indexes them now.
  Future<void> retryStuck() => _engine.retryStuckDocuments();

  /// Forgets the stuck documents; what is indexed stays findable.
  Future<void> dropStuck() => _engine.dropStuckDocuments();

  void _log(SearchEvent event) {
    switch (event) {
      case IndexingCompleted(:final stats, :final took):
        log(
          LogTopic.search,
          'Indexed: $stats in ${took.inMilliseconds} ms',
          level: LogLevel.debug,
        );
      case DocumentFailedEvent(
        :final kind,
        :final id,
        :final stage,
        :final error,
      ):
        log(
          LogTopic.search,
          '$kind/$id could not be indexed (${stage.name})',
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
        log(LogTopic.search, 'Rebuilding the index (${reason.name})');
      default:
        break;
    }
  }

  void dispose() {
    // Stopped at once; nothing waits for the stream to wind down.
    unawaited(_events.cancel());
    _engine.dispose();
    if (_ownsClient) _client.close();
  }
}
