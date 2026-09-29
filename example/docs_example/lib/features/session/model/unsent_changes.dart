import 'package:docs_example/features/sync_log/model/run_story.dart'
    show nounOfKind;
import 'package:flutter/foundation.dart' show immutable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show OutboxEntry;

/// What a user's outbox holds that the server does not have yet, counted
/// by row and in words — "1 new todo, 1 edited todo" — for the dialog that
/// forgets the user on this device, since it goes with their database. The
/// labs round's scenario SD-2 measures the same count.
///
/// A creation has no base version, an edit has one, a delete is a delete
/// (`OutboxEntry.isCreate`, `isDelete`). A row counts once, by what the
/// server would learn from all of its operations: new when one of them
/// creates it — an edit made after a failed send is a second operation of
/// the same new row — deleted when the last one deletes a row the server
/// has, edited otherwise. A row created and deleted here, never sent, is
/// no loss: it is not counted.
@immutable
final class UnsentChanges {
  /// The rows of [entries], the outbox's operations in the order they are
  /// sent.
  factory of(List<OutboxEntry> entries) {
    final rows = <(String, String), List<OutboxEntry>>{};
    for (final entry in entries) {
      (rows[(entry.kind, entry.entityId)] ??= []).add(entry);
    }
    // Kinds in the order the outbox meets them; in each, new, edited,
    // deleted.
    final counts = <String, Map<_Change, int>>{};
    var total = 0;
    for (final MapEntry(key: (kind, _), value: operations) in rows.entries) {
      final created = operations.any((operation) => operation.isCreate);
      final deleted = operations.last.isDelete;
      final change = switch ((created, deleted)) {
        (true, true) => null,
        (true, false) => _Change.created,
        (false, true) => _Change.deleted,
        (false, false) => _Change.edited,
      };
      if (change == null) continue;
      final ofKind = counts[kind] ??= {};
      ofKind[change] = (ofKind[change] ?? 0) + 1;
      total++;
    }
    return ._(total, [
      for (final MapEntry(key: kind, value: changes) in counts.entries)
        for (final change in _Change.values)
          if (changes[change] case final count?)
            _counted(count, change.word, kind),
    ]);
  }

  const new _(this.total, this._parts);

  /// How many rows the server would not get.
  final int total;

  final List<String> _parts;

  /// Whether everything reached the server.
  bool get isEmpty => total == 0;

  /// "1 new todo, 1 edited todo"; "nothing" when [isEmpty].
  String get words => _parts.isEmpty ? 'nothing' : _parts.join(', ');

  @override
  bool operator ==(Object other) =>
      other is UnsentChanges && other.total == total && other.words == words;

  @override
  int get hashCode => Object.hash(total, words);

  @override
  String toString() => 'UnsentChanges($total: $words)';
}

enum _Change {
  created('new'),
  edited('edited'),
  deleted('deleted');

  const new(this.word);

  final String word;
}

/// "1 new todo", "2 edited notes", "edited preferences".
String _counted(int count, String change, String kind) {
  final noun = nounOfKind(kind);
  // A kind named in the plural already has one row a user.
  if (noun.endsWith('s')) return '$change $noun';
  if (count == 1) return '1 $change $noun';
  final plural = noun.endsWith('y')
      ? '${noun.substring(0, noun.length - 1)}ies'
      : '${noun}s';
  return '$count $change $plural';
}
