import 'package:diacritic/diacritic.dart';
import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';

import '../database/database.dart';
import 'attachment_text.dart';
import 'search_lab_data.dart';

/// How this app indexes and what a query is allowed to look like.
///
/// The index folds accents by itself, so `sehir` already finds `şehir` and
/// the stored text keeps its glyphs — which is what makes the highlights
/// read like the row. Two things are left for the app:
///
/// - [SearchFolding.turkish] for dotless `ı`, which Unicode does not call a
///   variant of anything. Without it `isik` would never find `ışık`.
/// - [SearchConfig.queryVariants] for the long tail of Latin letters this
///   package carries no table for, through the `diacritic` package. It is
///   only ever applied to what the user typed, never to what is stored.
///
/// [SearchConfig.isTransient] is the other half of the bargain: it says
/// which failures of the attachment download are the conditions' fault
/// rather than the note's, and must not cost it a retry.
final appSearchConfig = SearchConfig(
  foldings: const {SearchFolding.turkish},
  queryVariants: (term) => [removeDiacritics(term)],
  isTransient: isTransientAttachmentFailure,
);

/// The app's search index: one [SearchEngine], started and stopped with the
/// app.
///
/// Everything that used to be here — watching tables, paging through rows by
/// `updated_at`, a pending queue, turning rows into documents — is the
/// engine's job now. What is left is the registration below, which is the
/// interesting part: what the app puts into the index, and where the text
/// comes from.
///
/// - `todos` is the bare table. Everything it needs is declared next to its
///   columns by the `Searchable` mixin.
/// - `notes` is wrapped, because part of what should be searchable is not in
///   the row: the text behind `attachment_url` has to be downloaded. The
///   engine writes the title first and the attachment text when it arrives,
///   so a note is searchable long before its document is.
/// - the Search lab's kinds show the same two shapes without any sync:
///   `articles` keep their text in child rows, `quotes` and `messages` are
///   plain columns.
///
/// Nothing in this app calls "reindex": SQLite triggers put every write into
/// the engine's queue, whoever made it — this device, a pull from another
/// one, or a conflict resolution. And nothing here builds a query: the whole
/// query side is the engine's too, down to the debounce of the search box.
class AppSearch {
  /// [client] downloads the attachments behind the notes; the session hands
  /// in one that carries the signed-in user's token, because an attachment
  /// is as private as its note.
  AppSearch(this._db, {http.Client? client, SearchConfig? config})
    : _client = client ?? http.Client(),
      _ownsClient = client == null,
      _config = config ?? appSearchConfig;

  final AppDatabase _db;
  final http.Client _client;
  final bool _ownsClient;
  final SearchConfig _config;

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

  /// Search as the user types: the debounce, dropping the answers of queries
  /// the user has typed past, and the empty field are all in here.
  ///
  /// [scopes] narrows it to the channels picked on the screen; a message in
  /// any of them is a hit, and a kind without channels has none.
  Stream<SearchResults> results(
    Stream<String> input, {
    Set<String>? kinds,
    Set<String>? scopes,
    SearchSort sort = SearchSort.relevance,
  }) => _engine.results(input, kinds: kinds, scopes: scopes, sort: sort);

  /// The channels of [kind] — its `SearchText.scope` values — that the index
  /// holds documents in, sorted: what the chips on the search screen are
  /// built from, and what a typed `#tag` may name. Nothing in the app keeps
  /// a list of them; the data is the list.
  Future<List<String>> scopesOf(String kind) => _engine.scopesOf(kind);

  /// [scopesOf], and a new list whenever indexing changes it.
  Stream<List<String>> watchScopesOf(String kind) =>
      _engine.watchScopesOf(kind);

  /// The row behind a hit, so tapping one can open it.
  Future<Row?> rowOf<Row>(SearchHit hit) => _engine.rowOf<Row>(hit);

  /// What the engine is doing: a progress bar, "documents per second", and
  /// the reason a document could not be indexed.
  Stream<SearchEvent> get events => _engine.events;

  /// The last rebuild the engine decided on, or null when it has decided on
  /// none.
  ///
  /// This is the only way to see the one that matters most: when a new
  /// version of the package changes how it stores documents, `start()`
  /// repairs the index before the first frame, long before any screen can
  /// listen to [events].
  RebuildStarted? get lastRebuild => _engine.lastRebuild;

  /// How far the index is — what the status line under the search box and
  /// the Search lab both show.
  Stream<IndexState> watchIndexState() => _engine.watchIndexState();

  /// How long the engine waits after a write before indexing, so a burst of
  /// writes becomes one pass. The Search lab shows it next to the time it
  /// measures from a write to the first hit.
  Duration get debounce => _config.indexDebounce;

  /// Installs the triggers, queues whatever was never indexed, and starts
  /// indexing [userId]'s rows in the background. It does not wait for the
  /// index to be complete — [indexNow] does.
  ///
  /// `todos` and `notes` carry a `user_id`, so their documents are filed
  /// under the user they belong to. The Search lab's kinds have no owner
  /// column and are indexed as shared — which, in a database that belongs to
  /// one user, is still that user's.
  Future<void> start({required String userId}) => _engine.start(userId: userId);

  /// Detaches from the user, after the indexing pass that is under way has
  /// finished — so nothing is written to the database after this returns.
  Future<void> stop() => _engine.stop();

  /// Indexes everything that is due and reports what it did. This is what
  /// tests and the Search lab call when they need the index to be current.
  Future<IndexStats> indexNow() => _engine.indexNow();

  /// Runs [body] with indexing paused — what a bulk insert does when it
  /// would rather index once at the end than after every batch.
  Future<T> withoutIndexing<T>(Future<T> Function() body) =>
      _engine.withoutIndexing(body);

  /// Throws the documents away and builds them again from the rows, beside
  /// the live index: a search keeps answering while this runs.
  Future<IndexStats> rebuild({Set<String>? kinds}) =>
      _engine.rebuild(kinds: kinds);

  /// Merges each kind's index into one b-tree — the fastest searches, at the
  /// price of blocking writes while it runs.
  Future<void> optimize({Set<String>? kinds}) => _engine.optimize(kinds: kinds);

  /// Checks the index tables and rebuilds the kinds SQLite reports as
  /// damaged, returning them.
  Future<Set<String>> verify({Set<String>? kinds}) =>
      _engine.verify(kinds: kinds);

  /// The documents the engine has given up on, with what went wrong.
  Future<List<StuckDocument>> stuckDocuments() => _engine.getStuckDocuments();

  /// Gives every stuck document a fresh budget and indexes them now.
  Future<void> retryStuck() => _engine.retryStuckDocuments();

  /// Forgets the stuck documents. What is already indexed stays findable.
  Future<void> dropStuck() => _engine.dropStuckDocuments();

  void dispose() {
    _engine.dispose();
    if (_ownsClient) _client.close();
  }
}
