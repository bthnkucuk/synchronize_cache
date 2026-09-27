import 'package:meta/meta.dart';
import 'package:search_engine/src/models/index_stats.dart';

/// What the engine reports while it indexes — the search side of
/// `SyncEvent`. Listen to `SearchEngine.events` for a progress bar, a
/// "something could not be indexed" banner, or logging.
sealed class const SearchEvent();

/// Which part of building a document failed.
enum IndexStage {
  /// Reading the row and turning it into title, description and scope.
  build,

  /// Writing the document to the index.
  write,

  /// The `content` callback, or writing what it returned.
  content,
}

/// Why everything of a kind is being indexed again.
enum RebuildReason {
  /// The first time this user's rows of a kind are indexed.
  firstStart,

  /// `SearchConfig.indexVersion` differs from what the documents were built
  /// with.
  indexVersion,

  /// `SearchEngine.rebuild()` — or `verify()`, for the kinds it found
  /// damaged, whether the app called it or the engine did after a search
  /// could not read a kind.
  manual,

  /// A new version of this package writes its tables differently.
  storageVersion,
}

/// An indexing pass has started on [queued] documents. A pass with nothing
/// to do says nothing at all.
@immutable
final class const IndexingStarted(final int queued) implements SearchEvent {
  @override
  String toString() => 'IndexingStarted($queued queued)';
}

/// One batch of a pass is done. [total] is what the pass knows about so far.
///
/// A pass counts what is left when it starts, when it has done all it knew
/// of, and otherwise at most once per `SearchConfig.progressInterval`: a row
/// written while it runs reaches [total] at the next count, not at once. The
/// last event of a pass that ran to its end always has `done == total`.
@immutable
final class const IndexingProgress(final int done, final int total)
    implements SearchEvent {
  /// Between 0 and 1, and 0 while nothing is known yet.
  double get progress => total > 0 ? done / total : 0;

  @override
  String toString() => 'IndexingProgress($done/$total)';
}

/// A pass has finished. [stats] is what `indexNow()` returns to its caller.
@immutable
final class const IndexingCompleted(final IndexStats stats, final Duration took)
    implements SearchEvent {
  @override
  String toString() => 'IndexingCompleted($stats in ${took.inMilliseconds}ms)';
}

/// Something failed that is not one document's doing.
///
/// Most often the pass itself — the database could not be read, the index
/// could not be opened. Nothing was lost: everything it had not finished is
/// still queued. `indexNow()` throws this error as well; a pass that nobody
/// awaited reports it only here.
///
/// With [kind] set, a search could not read that kind's index: SQLite found
/// its table damaged. The search answered without the kind (it is in
/// `SearchResults.failedKinds`), and the next pass checks the kind and
/// builds it again, as `SearchEngine.verify()` would. Said once per kind
/// while a user is signed in, not once per search.
@immutable
final class const IndexingErrorEvent(
  final Object error,
  final StackTrace stackTrace, {

  /// The kind a search found damaged; `null` when a pass failed.
  final String? kind,
}) implements SearchEvent {
  @override
  String toString() =>
      'IndexingErrorEvent(${kind == null ? '' : '$kind: '}$error)';
}

/// A pass had more failures than it is willing to report one by one; this
/// many were left out. They are counted in `IndexStats.failed` and are in
/// `getStuckDocuments()` once they run out of attempts.
@immutable
final class const IndexingFailuresSuppressed(final int suppressed)
    implements SearchEvent {
  @override
  String toString() => 'IndexingFailuresSuppressed($suppressed)';
}

/// One document could not be built, written or filled with its content. The
/// rest of the pass went on.
@immutable
final class const DocumentFailedEvent({
  required final String kind,
  required final String id,
  required final String userId,

  /// Where it went wrong.
  required final IndexStage stage,
  required final Object error,

  /// Whether the engine will try this document again. `false` means it has
  /// used up `SearchConfig.maxTryCount` (or, for a content that kept failing
  /// for reasons of the environment, `SearchConfig.contentGiveUpAfter`) and
  /// is now one of `getStuckDocuments()`.
  required final bool willRetry,

  /// Whether the failure describes the conditions rather than the document:
  /// no connection, a timeout, a server that is down. Such a failure does
  /// not use up the document's retry budget.
  required final bool isEnvironmental,
}) implements SearchEvent {
  @override
  String toString() =>
      'DocumentFailedEvent($kind/$id, $stage, willRetry: $willRetry, '
      'environmental: $isEnvironmental, $error)';
}

/// Every row of [kinds] is being queued again, for [reason].
@immutable
final class const RebuildStarted(
  final Set<String> kinds,
  final RebuildReason reason, {

  /// When the engine decided to build them again.
  required final DateTime at,
}) implements SearchEvent {
  @override
  String toString() => 'RebuildStarted($kinds, $reason, at $at)';
}
