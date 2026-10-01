/// What `SearchResults.failedKinds` holds for a kind whose damage
/// `SearchEngine.simulateDamage` made up: the index of [kind] for [userId]
/// was never touched, and behaves as a damaged one until the pass that
/// repairs it.
final class const SimulatedIndexDamage(
  /// The kind that was made to look damaged.
  final String kind,

  /// The user whose index of it.
  final String userId,
) implements Exception {
  @override
  String toString() =>
      'SimulatedIndexDamage($kind): the index of "$kind" behaves as if '
      'SQLite had found it damaged (SearchEngine.simulateDamage); the next '
      'pass builds it again';
}

/// Throw this from a `content` callback (or wrap the error in it) when the
/// text could not be fetched for a reason that says nothing about the row:
/// no connection, a request that timed out, a server that is down.
///
/// The engine retries such a document without spending an attempt from
/// `SearchConfig.maxTryCount`, so a device that was offline for an afternoon
/// does not come back with an index full of stuck documents. It does give up
/// after `SearchConfig.contentGiveUpAfter`, so a URL that will never answer
/// is not retried for ever.
///
/// ```dart
/// content: (note) async {
///   try {
///     return await fetchTranscript(note.url);
///   } on HttpException catch (e) {
///     throw SearchRetryLater('transcript of ${note.id}', cause: e);
///   }
/// }
/// ```
final class const SearchRetryLater(
  /// What was being fetched, for the message.
  final String what, {

  /// The error this one stands in for, when there is one.
  final Object? cause,
}) implements Exception {
  @override
  String toString() => cause == null
      ? 'SearchRetryLater($what)'
      : 'SearchRetryLater($what): $cause';
}
