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
