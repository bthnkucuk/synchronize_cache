import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_folding.dart';

/// How the search engine indexes: the counterpart of `SyncConfig`.
///
/// Every field has a default that works; pass the ones your app cares about
/// and use [copyWith] to derive variants (tests usually shorten [debounce]
/// and the backoff).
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

  /// How long the engine waits after a write before draining the queue, so a
  /// burst of writes is indexed once. `indexNow()` ignores it.
  final Duration debounce = const Duration(milliseconds: 250),

  /// How many queued rows one pass reads at a time. A drain keeps taking
  /// batches until nothing is due.
  final int batchSize = 200,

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

  /// How long a document may keep failing for reasons it is not to blame
  /// for before the engine stops trying. A URL that has answered nothing
  /// for a week will not answer tomorrow either.
  final Duration contentGiveUpAfter = const Duration(days: 7),

  /// How much of the content a snippet shows, in tokens. FTS5 accepts at
  /// most 64.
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

  /// How often a `watch` may re-run while the index is being written. A
  /// bulk drain writes a hundred thousand documents in a few hundred
  /// batches; a result list that re-ran for each of them would keep a device
  /// busy for nothing. The last state is always delivered.
  final Duration watchThrottle = const Duration(milliseconds: 300),

  /// Documents one pass may index before the engine tidies the tables it
  /// wrote to. Bounded merge steps, never a blocking `optimize`.
  final int mergeAfterDocuments = 2000,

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
  /// Returns a copy with the given fields replaced. A callback cannot be
  /// cleared this way; build a new [SearchConfig] for that.
  SearchConfig copyWith({
    Set<SearchFolding>? foldings,
    Iterable<String> Function(String term)? queryVariants,
    Duration? debounce,
    int? batchSize,
    int? maxTryCount,
    int? indexVersion,
    Duration? backoffMin,
    Duration? backoffMax,
    int? contentConcurrency,
    Duration? contentGiveUpAfter,
    bool Function(Object error)? isTransient,
    int? mergeAfterDocuments,
    int? maxFailureEventsPerDrain,
    int? snippetTokens,
    int? minQueryLength,
    (double, double, double)? weights,
    Duration? watchThrottle,
  }) => SearchConfig(
    foldings: foldings ?? this.foldings,
    queryVariants: queryVariants ?? this.queryVariants,
    debounce: debounce ?? this.debounce,
    batchSize: batchSize ?? this.batchSize,
    maxTryCount: maxTryCount ?? this.maxTryCount,
    indexVersion: indexVersion ?? this.indexVersion,
    backoffMin: backoffMin ?? this.backoffMin,
    backoffMax: backoffMax ?? this.backoffMax,
    contentConcurrency: contentConcurrency ?? this.contentConcurrency,
    contentGiveUpAfter: contentGiveUpAfter ?? this.contentGiveUpAfter,
    isTransient: isTransient ?? this.isTransient,
    mergeAfterDocuments: mergeAfterDocuments ?? this.mergeAfterDocuments,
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
