import 'package:meta/meta.dart';

/// How far the index is — what a "42 notes indexed, 3 waiting" line in the
/// app is made of. Watched with `SearchEngine.watchIndexState()`.
@immutable
final class const IndexState({
  /// Documents the signed-in user can find, shared ones included.
  final int documents = 0,

  /// Rows waiting to be indexed, stuck ones excluded.
  final int queued = 0,

  /// Documents that used up their retry budget. See
  /// `SearchEngine.getStuckDocuments()`.
  final int stuck = 0,

  /// Documents that are indexed but still waiting for their `content`.
  final int contentPending = 0,

  /// Whether a pass is running right now.
  final bool isIndexing = false,

  /// Whether indexing is paused — writes are still queued, nothing is
  /// written.
  final bool isPaused = false,
}) {
  /// Whether everything that can be indexed is indexed.
  bool get isUpToDate => queued == 0 && !isIndexing;

  @override
  bool operator ==(Object other) =>
      other is IndexState &&
      documents == other.documents &&
      queued == other.queued &&
      stuck == other.stuck &&
      contentPending == other.contentPending &&
      isIndexing == other.isIndexing &&
      isPaused == other.isPaused;

  @override
  int get hashCode => Object.hash(
    documents,
    queued,
    stuck,
    contentPending,
    isIndexing,
    isPaused,
  );

  @override
  String toString() =>
      'IndexState(documents: $documents, queued: $queued, stuck: $stuck, '
      'contentPending: $contentPending, isIndexing: $isIndexing, '
      'isPaused: $isPaused)';
}
