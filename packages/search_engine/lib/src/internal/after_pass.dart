import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// What happens once an indexing pass is over: a rebuild whose rows have all
/// had their turn is swapped in, the tables a lot of writing went through are
/// tidied, and the document that is waiting out the shortest backoff decides
/// when the engine wakes up again.
@internal
final class AfterPass {
  AfterPass({
    required this.queue,
    required this.transport,
    required this.config,
    required this.bindings,
  });

  final SearchQueueService queue;
  final SearchTransport transport;
  final SearchConfig config;
  final Map<String, SourceBinding> bindings;

  int _indexedSinceMerge = 0;

  /// Swaps in every kind whose new table has had its turn: every row of this
  /// user has been tried once, and what is left owes only its content or has
  /// failed — and a row that failed must not keep a whole kind on the old
  /// generation until it stops failing, which may be never.
  Future<void> swapRebuiltKinds(String userId) async {
    for (final binding in bindings.values) {
      final scope = binding.userScope(userId);
      if (!transport.isRebuilding(binding.kind, userId: scope)) continue;
      final left = await queue.countUnattempted(
        userId: scope,
        kind: binding.kind,
      );
      if (left == 0) {
        await transport.finishRebuild(binding.kind, userId: scope);
      }
    }
  }

  /// Tidies the index after enough documents have gone through it, in
  /// bounded steps that leave the database usable.
  Future<void> maintain(IndexStats stats) async {
    _indexedSinceMerge += stats.indexed + stats.removed;
    if (_indexedSinceMerge < config.mergeAfterDocuments) return;
    _indexedSinceMerge = 0;
    await transport.merge(bindings.keys);
  }

  /// When the earliest document that is waiting out a backoff is due, or
  /// `null` when none is.
  Future<DateTime?> nextWakeUp(String userId) => queue.nextAttemptAt(
    userId: userId,
    kinds: bindings.keys.toSet(),
    maxTryCount: config.maxTryCount,
  );
}
