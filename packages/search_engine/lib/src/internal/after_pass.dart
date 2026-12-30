import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// What happens once an indexing pass is over: a rebuild whose rows have all
/// had their turn is swapped in, the tables the pass left in pieces are
/// tidied, and the document that is waiting out the shortest backoff decides
/// when the engine wakes up again.
@internal
final class AfterPass {
  const AfterPass({
    required this.queue,
    required this.transport,
    required this.config,
    required this.bindings,
  });

  final SearchQueueService queue;
  final SearchTransport transport;
  final SearchConfig config;
  final Map<String, SourceBinding> bindings;

  /// Swaps in every kind whose new table has had its turn: every row of this
  /// user has been tried once, and what is left owes only its content or has
  /// failed — and a row that failed must not keep a whole kind on the old
  /// generation until it stops failing, which may be never. Returns the
  /// kinds it swapped in.
  Future<Set<String>> swapRebuiltKinds(String userId) async {
    final swapped = <String>{};
    for (final binding in bindings.values) {
      var didSwap = false;
      var stillRebuilding = false;
      for (final scope in binding.userScopes(userId)) {
        if (!transport.isRebuilding(binding.kind, userId: scope)) continue;
        final left = await queue.countUnattempted(
          userId: scope,
          kind: binding.kind,
        );
        if (left == 0) {
          await transport.finishRebuild(binding.kind, userId: scope);
          didSwap = true;
        } else {
          stillRebuilding = true;
        }
      }
      if (didSwap && !stillRebuilding) swapped.add(binding.kind);
    }
    return swapped;
  }

  /// Puts the tables [userId] searches back into shape when a pass left
  /// them in pieces — a first index, a repair, a rebuild — in bounded steps
  /// that leave the database usable. A table in shape costs one small read.
  Future<void> maintain(String userId) =>
      transport.merge(bindings.keys, userId: userId);

  /// When the earliest document that is waiting out a backoff is due, or
  /// `null` when none is.
  Future<DateTime?> nextWakeUp(String userId) => queue.nextAttemptAt(
    userId: userId,
    kinds: bindings.keys.toSet(),
    maxTryCount: config.maxTryCount,
  );
}
