import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_document.dart';

/// One write of an indexing pass, as a transport takes them in bulk.
///
/// A pass hands the writes of a batch to `SearchTransport.writeAll` in one
/// list, so that a backend which can send a batch in one round trip does.
/// On a device that round trip is the dominant cost of indexing — not
/// SQLite, but the message to the isolate or worker that runs it, once per
/// statement — and a document used to take four of them.
@internal
sealed class SearchWrite {
  const SearchWrite();

  /// Id of the row the document was built from.
  String get originalId;

  /// The registered kind the document belongs to.
  String get kind;

  /// Its owner, `''` for the documents of a table without a user column.
  String get userId;
}

/// Insert [document], or replace what is indexed for it.
///
/// With [keepContent] the `content` the content pass wrote earlier is
/// carried over, inside the database: the first pass writes every document
/// this way, because its content arrives later, if it has any.
@internal
final class SearchUpsert extends SearchWrite {
  /// Builds the write of [document].
  const SearchUpsert(this.document, {required this.keepContent});

  /// What is written.
  final SearchDocument document;

  /// Whether the content already indexed for the document stays.
  final bool keepContent;

  @override
  String get originalId => document.originalId;

  @override
  String get kind => document.kind;

  @override
  String get userId => document.userId;

  @override
  String toString() => 'SearchUpsert($document, keepContent: $keepContent)';
}

/// Replace only the content of a document that is already indexed — what
/// the content pass writes once a `content` callback has answered.
///
/// [ifQueuedSeq] is the `search_queue.seq` the content was resolved for: a
/// backend that can check it writes nothing when the row has changed since,
/// because a callback that comes back after its row changed again must not
/// write yesterday's text over today's. The newer version is queued and
/// passes here once more.
@internal
final class SearchContentWrite extends SearchWrite {
  /// Builds the write.
  const SearchContentWrite({
    required this.originalId,
    required this.kind,
    required this.userId,
    required this.content,
    this.ifQueuedSeq,
  });

  @override
  final String originalId;

  @override
  final String kind;

  @override
  final String userId;

  /// The text the callback returned, already cut to
  /// `SearchConfig.maxContentLength`.
  final String content;

  /// See the class comment.
  final int? ifQueuedSeq;

  @override
  String toString() =>
      'SearchContentWrite($kind/$originalId of "$userId", '
      '${content.length} chars, ifQueuedSeq: $ifQueuedSeq)';
}

/// Remove the document of a row that is gone, soft-deleted or filtered out.
@internal
final class SearchDelete extends SearchWrite {
  /// Builds the write.
  const SearchDelete({
    required this.originalId,
    required this.kind,
    required this.userId,
  });

  @override
  final String originalId;

  @override
  final String kind;

  @override
  final String userId;

  @override
  String toString() => 'SearchDelete($kind/$originalId of "$userId")';
}
