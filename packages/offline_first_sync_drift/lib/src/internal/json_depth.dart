import 'package:meta/meta.dart';

/// How deep a row the server sends may nest: objects and arrays inside one
/// another, the row itself the first level.
///
/// Decoding takes JSON of any depth. Encoding it again — into the outbox,
/// into a conflict's mark, through a column's JSON converter — comparing it
/// and printing it recurse, and run out of stack a few thousand levels down:
/// a row nested 100,000 deep failed the transaction it was written in, at
/// every sync. No record of an app nests anywhere near this deep.
@internal
const int maxRowDepth = 256;

/// Whether [value] nests objects and arrays more than [limit] levels deep.
///
/// Walked with a list of its own rather than by recursion, so that it
/// answers for any depth.
@internal
bool nestsDeeperThan(Object? value, int limit) {
  final pending = <(Object?, int)>[(value, 1)];
  while (pending.isNotEmpty) {
    final (current, level) = pending.removeLast();
    final Iterable<Object?> children;
    if (current is Map) {
      children = current.values;
    } else if (current is List) {
      children = current;
    } else {
      continue;
    }
    if (level > limit) return true;
    for (final child in children) {
      if (child is Map || child is List) pending.add((child, level + 1));
    }
  }
  return false;
}
