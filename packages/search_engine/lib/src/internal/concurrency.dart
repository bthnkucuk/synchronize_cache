import 'dart:async';
import 'dart:math' as math;

import 'package:meta/meta.dart';

/// Runs [task] for every item, never more than [limit] of them at a time.
///
/// The content callbacks are the only part of indexing that waits for
/// something outside the database, so they are the only part that has to be
/// held back: fifty rows of a first sync must not open fifty connections.
/// [task] must not throw — one failure would leave the others hanging.
@internal
Future<void> forEachLimited<T>(
  List<T> items, {
  required int limit,
  required Future<void> Function(T item) task,
}) async {
  var next = 0;
  Future<void> worker() async {
    // `next` only moves between awaits, so no two workers take the same item.
    while (next < items.length) {
      await task(items[next++]);
    }
  }

  await Future.wait([
    for (var i = 0; i < math.min(math.max(limit, 1), items.length); i++)
      worker(),
  ]);
}
