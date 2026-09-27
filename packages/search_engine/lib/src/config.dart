import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_folding.dart';

/// How the search engine indexes: the counterpart of `SyncConfig`.
///
/// Every field has a default that works; pass the ones your app cares about
/// and use [copyWith] to derive variants (tests usually shorten
/// [indexDebounce] and the backoff).
@immutable
final class const SearchConfig({
  /// Letters the tokenizer does not fold, which a query should find anyway:
  /// Turkish `ı`, German `ß`, Nordic `ø`/`æ`, Greek tonos, Russian `ё`. See
  /// [SearchFolding]; accents (`é`, `ş`, `ğ`, `ő`) need nothing here,
  /// because the index folds them itself.
  ///
  /// Configure the languages your app is written in: only those let a query
  /// with plain letters find the special ones (`igdir` → `Iğdır`). The other
  /// direction — a query that already contains `ß` or `ı` — always works.
  final Set<SearchFolding> foldings = const {},

  /// More spellings of one query word, from the app. They are tried next to
  /// the built-in ones and count against the same cap.
  ///
  /// The place for a package like `diacritic`, which folds the long tail of
  /// Latin letters this package does not carry a table for:
  ///
  /// ```dart
  /// SearchConfig(queryVariants: (term) => [removeDiacritics(term)])
  /// ```
  final Iterable<String> Function(String term)? queryVariants,

  /// How long the engine waits after a write before it starts a pass, so a
  /// burst of writes is indexed once. `indexNow()` ignores it.
  ///
  /// The write side of indexing. What a search field waits after the last
  /// keystroke is another delay, `SearchEngine.results(debounce:)`.
  final Duration indexDebounce = const Duration(milliseconds: 250),

  /// How many queued rows one pass reads at a time. A drain keeps taking
  /// batches until nothing is due.
  ///
  /// A batch is one transaction and one statement batch, so bigger is
  /// cheaper per document — 500 indexed 16% faster than 200 at 20,000
  /// documents, 1,000 another 5% — but a batch holds the database for as
  /// long as it takes, and a search asked in the meantime waits for it.
  final int batchSize = 500,

  /// How often a pass counts again what is left to do, for the `total` of
  /// `IndexingProgress`.
  ///
  /// A count reads every row that is left, so a pass does not count before
  /// each batch: once when it starts, then at most this often, and once more
  /// when it has done everything it knew of — which is what keeps
  /// `done == total` true for its last event. A row written while the pass
  /// runs reaches the total at the next count. The engine's clock decides
  /// what "this often" is, so a test that moves the clock moves it too.
  final Duration progressInterval = const Duration(milliseconds: 500),

  /// Failed attempts a document gets before it counts as stuck and is left
  /// alone. A change to the row resets its counter.
  final int maxTryCount = 5,

  /// Bump this after changing what goes into the index (a new field, a
  /// different normalizer): the next `start()` drops the documents built
  /// with the old version and indexes every row again.
  final int indexVersion = 1,

  /// Delay before the first retry of a failed document. Every further
  /// attempt doubles it, up to [backoffMax].
  final Duration backoffMin = const Duration(seconds: 2),

  /// Longest delay between two attempts of the same document.
  final Duration backoffMax = const Duration(minutes: 5),

  /// How many `content` callbacks may be in flight at once. They are the
  /// only part of indexing that waits for something else — a file, a
  /// server — so this is the one knob that decides how hard a first sync
  /// leans on the network.
  final int contentConcurrency = 3,

  /// How long one `content` callback may take. One that has not answered
  /// by then has failed for a reason its row is not to blame for — a
  /// `TimeoutException`, which costs no attempt: it is tried again after a
  /// backoff and parked after [contentGiveUpAfter], like a server that is
  /// down.
  ///
  /// Without it one callback that never answers — a request on a socket
  /// that went silent, an HTTP client without a timeout of its own — holds
  /// its batch for good, and the titles written in the meantime with it:
  /// they wait for the batch to end. A minute is what a phone needs to
  /// fetch and read a document it could index at all (5 MB at a slow
  /// 1 Mbit/s is 40 s), and as long as a stuck request may hold everything
  /// behind it. Raise it for attachments that take longer.
  ///
  /// A sign-out, a switch to another user and `dispose` wait for no
  /// callback at all; see `SearchEngine.stop`.
  final Duration contentTimeout = const Duration(minutes: 1),

  /// How long a document may keep failing for reasons it is not to blame
  /// for before the engine stops trying. A URL that has answered nothing
  /// for a week will not answer tomorrow either.
  final Duration contentGiveUpAfter = const Duration(days: 7),

  /// How many `content` texts are written per transaction, at most.
  ///
  /// Texts are written as their callbacks answer, a chunk at a time, instead
  /// of once the whole batch has answered: two hundred notes with a 500 KB
  /// attachment each would otherwise be 100 MB held in memory before the
  /// first of them reached the index. A chunk is cut short by
  /// [contentWriteChunkBytes] as well, so this many go together only while
  /// they are small. Every chunk is a commit, and every commit costs FTS5 a
  /// segment, which is why the count is not smaller: 20 texts per commit
  /// spent a quarter of a content pass on segments.
  final int contentWriteChunk = 200,

  /// How much `content` text a chunk holds before it is written, in bytes of
  /// memory — about two per character. About two chunks and the callbacks
  /// in flight is what waits at any moment; a text bigger than this is
  /// written on its own.
  final int contentWriteChunkBytes = 2 * 1024 * 1024,

  /// The longest `content` the index keeps, in UTF-16 code units — what
  /// `String.length` counts. Longer texts are cut to it before they are
  /// written; `null` keeps everything.
  ///
  /// The one knob that bounds the size of the index when attachments are
  /// big: a transcript of a whole book costs as much index as its text, and
  /// the index is on the device. What is cut off is not found — a match
  /// further into a document than this does not make it a hit. Titles and
  /// descriptions are never cut.
  final int? maxContentLength,

  /// How much of the content a snippet shows around its first match, in
  /// trigram tokens — about as many characters, plus two.
  final int snippetTokens = 32,

  /// The shortest word worth searching for. A query whose every word is
  /// shorter than this is not run at all: the results come back empty, with
  /// `SearchResults.tooShort` set, and nothing reaches the database.
  ///
  /// Three, because that is what a trigram index holds: below it there is
  /// nothing to look up, and a package that pretended otherwise would have
  /// a search field whose first two keystrokes behave differently from the
  /// third — other rows, other ranking, other spelling rules.
  ///
  /// An app whose words are shorter than three characters — Chinese and
  /// Japanese, where two characters are a whole word — sets it lower and
  /// gets the `LIKE` fallback for those queries: exact characters over the
  /// titles and descriptions of one kind, newest first, with no folding and
  /// no index behind it. That is a deliberate scan, which is why it is the
  /// app that asks for it.
  final int minQueryLength = 3,

  /// What a match is worth in the title, the description and the content.
  ///
  /// This is what ranking rests on: with a trigram index the statistical
  /// part of bm25 barely moves (every three-character sequence is about as
  /// common as any other), so where a word was found says far more than how
  /// often it occurs.
  final (double title, double description, double content) weights = (10, 4, 1),

  /// How often a `watch` — and `watchIndexState()` — may re-run while the
  /// index is being written. A bulk drain writes a hundred thousand
  /// documents in a few hundred batches; a result list or a status line that
  /// re-ran for each of them would keep a device busy for nothing. The last
  /// state is always delivered.
  final Duration watchThrottle = const Duration(milliseconds: 300),

  /// How often a `watch` may re-run while an indexing pass is running.
  ///
  /// A pass that writes a hundred thousand documents changes the index for a
  /// minute; a result list that re-ran every [watchThrottle] all that time
  /// would run a slow query — slow, because the pass has the database — a
  /// few times a second, and the pass would crawl for it. So while a pass
  /// runs a watch re-runs this often at most, and once more the moment the
  /// pass is over, which is the state that stays.
  final Duration watchThrottleWhileIndexing = const Duration(seconds: 2),

  /// Most pieces a table may be in before the engine merges it, after the
  /// pass that wrote it. FTS5 leaves a table written in a hurry — a first
  /// index, a repair, a rebuild — in many segments, and every one of them
  /// costs a query a lookup per term: a search over a table in hundreds of
  /// pieces took four times as long as over the same table in a few. A table
  /// under this is left alone. Bounded merge steps, never a blocking
  /// `optimize`.
  final int maxSegments = 32,

  /// Most `DocumentFailedEvent`s one pass reports. A first sync of a broken
  /// table would otherwise drown every other event; after this many, one
  /// summary says how many were left out. `IndexStats.failed` counts them
  /// all either way.
  final int maxFailureEventsPerDrain = 100,

  /// Says whether an error from a `content` callback is worth retrying for
  /// free — "the network was down", not "this row is broken".
  ///
  /// [TimeoutException] and [SearchRetryLater] already count as transient;
  /// add what your own stack throws (an `http` `ClientException`, a
  /// `SocketException` on platforms that have one). Errors are matched by
  /// what they are, never by the name of their type: those are minified on
  /// the web.
  final bool Function(Object error)? isTransient,
}) {
  /// Returns a copy with the given fields replaced. A callback, and a
  /// [maxContentLength] that is set, cannot be cleared this way; build a new
  /// [SearchConfig] for that.
  SearchConfig copyWith({
    Set<SearchFolding>? foldings,
    Iterable<String> Function(String term)? queryVariants,
    Duration? indexDebounce,
    int? batchSize,
    Duration? progressInterval,
    int? maxTryCount,
    int? indexVersion,
    Duration? backoffMin,
    Duration? backoffMax,
    int? contentConcurrency,
    Duration? contentTimeout,
    Duration? contentGiveUpAfter,
    int? contentWriteChunk,
    int? contentWriteChunkBytes,
    int? maxContentLength,
    bool Function(Object error)? isTransient,
    Duration? watchThrottleWhileIndexing,
    int? maxSegments,
    int? maxFailureEventsPerDrain,
    int? snippetTokens,
    int? minQueryLength,
    (double, double, double)? weights,
    Duration? watchThrottle,
  }) => SearchConfig(
    foldings: foldings ?? this.foldings,
    queryVariants: queryVariants ?? this.queryVariants,
    indexDebounce: indexDebounce ?? this.indexDebounce,
    batchSize: batchSize ?? this.batchSize,
    progressInterval: progressInterval ?? this.progressInterval,
    maxTryCount: maxTryCount ?? this.maxTryCount,
    indexVersion: indexVersion ?? this.indexVersion,
    backoffMin: backoffMin ?? this.backoffMin,
    backoffMax: backoffMax ?? this.backoffMax,
    contentConcurrency: contentConcurrency ?? this.contentConcurrency,
    contentTimeout: contentTimeout ?? this.contentTimeout,
    contentGiveUpAfter: contentGiveUpAfter ?? this.contentGiveUpAfter,
    contentWriteChunk: contentWriteChunk ?? this.contentWriteChunk,
    contentWriteChunkBytes:
        contentWriteChunkBytes ?? this.contentWriteChunkBytes,
    maxContentLength: maxContentLength ?? this.maxContentLength,
    isTransient: isTransient ?? this.isTransient,
    watchThrottleWhileIndexing:
        watchThrottleWhileIndexing ?? this.watchThrottleWhileIndexing,
    maxSegments: maxSegments ?? this.maxSegments,
    maxFailureEventsPerDrain:
        maxFailureEventsPerDrain ?? this.maxFailureEventsPerDrain,
    snippetTokens: snippetTokens ?? this.snippetTokens,
    minQueryLength: minQueryLength ?? this.minQueryLength,
    weights: weights ?? this.weights,
    watchThrottle: watchThrottle ?? this.watchThrottle,
  );

  /// How long to wait before trying a document again that has been failing
  /// for [pending] without spending an attempt: as long as it has been
  /// waiting, within [backoffMin] and [backoffMax].
  ///
  /// A row that went wrong a minute ago is worth another look soon; one that
  /// has been unreachable since yesterday is not, and should not keep a
  /// device busy asking.
  Duration backoffWhilePending(Duration pending) {
    if (pending < backoffMin) return backoffMin;
    return pending > backoffMax ? backoffMax : pending;
  }

  /// Delay before attempt number [tryCount] (1 = the first retry), doubling
  /// from [backoffMin] and never longer than [backoffMax].
  Duration backoffFor(int tryCount) {
    if (tryCount <= 1) return backoffMin;
    // Beyond 30 doublings the shift would overflow into a negative delay,
    // and every sane [backoffMax] has been reached long before that.
    if (tryCount > 30) return backoffMax;
    final doubled = backoffMin * (1 << (tryCount - 1));
    return doubled > backoffMax ? backoffMax : doubled;
  }
}
