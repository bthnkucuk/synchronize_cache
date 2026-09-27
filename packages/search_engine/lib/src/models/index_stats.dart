import 'package:meta/meta.dart';

/// What one indexing pass did — the search-side counterpart of `SyncStats`.
@immutable
final class const IndexStats({
  /// Documents written or refreshed.
  final int indexed = 0,

  /// Documents removed because their row is gone, deleted or filtered out.
  final int removed = 0,

  /// Attempts that failed, wherever they failed: building the document,
  /// writing it, or fetching its content. The documents stay queued and are
  /// tried again until `SearchConfig.maxTryCount`.
  final int failed = 0,

  /// Documents whose `content` callback answered and was written.
  final int contentResolved = 0,

  /// Documents whose content was still outstanding when the pass ended —
  /// the callback failed, and they are waiting for another turn.
  final int contentPending = 0,
}) {
  /// Whether the pass had nothing to do.
  bool get isEmpty =>
      indexed == 0 &&
      removed == 0 &&
      failed == 0 &&
      contentResolved == 0 &&
      contentPending == 0;

  /// Totals of two passes, so a drain can add up its batches.
  IndexStats operator +(IndexStats other) => IndexStats(
    indexed: indexed + other.indexed,
    removed: removed + other.removed,
    failed: failed + other.failed,
    contentResolved: contentResolved + other.contentResolved,
    contentPending: contentPending + other.contentPending,
  );

  @override
  bool operator ==(Object other) =>
      other is IndexStats &&
      indexed == other.indexed &&
      removed == other.removed &&
      failed == other.failed &&
      contentResolved == other.contentResolved &&
      contentPending == other.contentPending;

  @override
  int get hashCode =>
      Object.hash(indexed, removed, failed, contentResolved, contentPending);

  @override
  String toString() =>
      'IndexStats(indexed: $indexed, removed: $removed, failed: $failed, '
      'contentResolved: $contentResolved, contentPending: $contentPending)';
}
