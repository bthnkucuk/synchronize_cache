import 'package:docs_example/features/session/model/unsent_changes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What the forget dialog names as lost with a user's database: the rows
/// the outbox would still tell the server about — a creation has no base,
/// an edit has one, a delete is a delete (the labs round's SD-2).
void main() {
  var next = 0;
  OutboxEntry op(
    String kind,
    String id, {
    bool delete = false,
    bool based = false,
  }) => OutboxEntry(
    opId: 'op-${next++}',
    kind: kind,
    entityId: id,
    operationType: delete ? OpType.delete : OpType.upsert,
    queuedAt: DateTime.utc(2026, 9, 29, 10, 0, next),
    tryCount: 0,
    stuck: false,
    baseUpdatedAt: based || delete ? DateTime.utc(2026, 9, 29, 9) : null,
  );

  test('a new todo and an edited one: "1 new todo, 1 edited todo"', () {
    final unsent = UnsentChanges.of([
      op('todos', 'new'),
      op('todos', 'sent', based: true),
    ]);
    expect(unsent.total, 2);
    expect(unsent.words, '1 new todo, 1 edited todo');
    expect(unsent.isEmpty, isFalse);
  });

  test('a row counts once: an edit queued after a failed send of its '
      'creation is still a new row; created and deleted here is no loss', () {
    final unsent = UnsentChanges.of([
      op('todos', 'a'),
      op('todos', 'a', based: true),
      op('todos', 'b'),
      op('todos', 'b', delete: true),
    ]);
    expect(unsent.total, 1);
    expect(unsent.words, '1 new todo');
  });

  test('kinds in the order the outbox meets them; new, edited, deleted in '
      'each; plurals', () {
    final unsent = UnsentChanges.of([
      op('notes', 'n1', based: true),
      op('todos', 't1', delete: true),
      op('notes', 'n2'),
      op('notes', 'n3'),
      op('todos', 't2'),
      op('preferences', 'p', based: true),
      op('counters', 'c1', based: true),
      op('counters', 'c2', based: true),
    ]);
    expect(unsent.total, 8);
    expect(
      unsent.words,
      '2 new notes, 1 edited note, 1 new todo, 1 deleted todo, '
      'edited preferences, 2 edited tallies',
    );
  });

  test('an empty outbox: nothing is lost', () {
    final unsent = UnsentChanges.of(const []);
    expect(unsent.isEmpty, isTrue);
    expect(unsent.words, 'nothing');
  });
}
