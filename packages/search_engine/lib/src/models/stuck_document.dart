import 'package:meta/meta.dart';

/// A document the engine has given up on for now: its row failed to be
/// indexed `SearchConfig.maxTryCount` times, or its content kept failing for
/// longer than `SearchConfig.contentGiveUpAfter`.
///
/// It is not retried until something happens: the row changes, or the app
/// calls `SearchEngine.retryStuckDocuments()`. The document that is in the
/// index — if any — is untouched and still findable; what is stuck is the
/// attempt to build a newer one.
@immutable
final class const StuckDocument({
  /// The kind of the row that could not be indexed.
  required final String kind,

  /// Its id.
  required final String id,

  /// Its owner, `''` for the rows of a table without a user column.
  required final String userId,

  /// How often it has been tried.
  required final int tryCount,

  /// What went wrong the last time, as the engine saw it.
  required final String? lastError,

  /// When that was.
  required final DateTime? lastTriedAt,
}) {
  @override
  String toString() =>
      'StuckDocument($kind/$id, tries: $tryCount, error: $lastError)';
}
