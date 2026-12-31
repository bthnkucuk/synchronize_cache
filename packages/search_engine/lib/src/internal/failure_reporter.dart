import 'package:meta/meta.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// Reports the documents one pass could not index, up to a point.
///
/// A first sync of a table the app cannot read produces one failure per row;
/// fifty thousand events would drown everything else an app listens for and
/// cost more than the indexing. After [cap] of them, one summary says how
/// many were left out — `IndexStats.failed` counts them all either way, and
/// every one of them is still in `getStuckDocuments()` once it runs out of
/// attempts.
@internal
final class FailureReporter({
  required final void Function(SearchEvent) emit,
  required final int cap,
}) {
  int _reported = 0;
  int _suppressed = 0;

  /// Says that one document failed, unless enough has been said already.
  void report(
    SearchQueueRow row,
    Object error, {
    required IndexStage stage,
    required bool willRetry,
    required bool isEnvironmental,
  }) {
    if (_reported >= cap) {
      _suppressed++;
      return;
    }
    _reported++;
    emit(
      DocumentFailedEvent(
        kind: row.kind,
        id: row.entityId,
        userId: row.userId,
        stage: stage,
        error: error,
        willRetry: willRetry,
        isEnvironmental: isEnvironmental,
      ),
    );
  }

  /// Ends the pass: says how many failures were left out, when there were
  /// any.
  void finish() {
    if (_suppressed == 0) return;
    emit(IndexingFailuresSuppressed(_suppressed));
    _suppressed = 0;
  }
}
