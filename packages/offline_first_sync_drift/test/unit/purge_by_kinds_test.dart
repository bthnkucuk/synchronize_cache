// `purgeOlderThan(kinds:)` (the labs round): giving up on one kind's old
// edits used to be `getOutboxEntries(kinds:)` and an `ackOutbox` of what it
// found — the docs app's W9.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNotNull, isNull;

import '../fixtures/test_database.dart';

final _old = DateTime.utc(2026, 9, 20);
final _threshold = DateTime.utc(2026, 9, 25);
final _new = DateTime.utc(2026, 9, 29);

UpsertOp _op(String kind, String id, DateTime at) => UpsertOp(
  opId: '$kind-$id',
  kind: kind,
  id: id,
  localTimestamp: at,
  payloadJson: {'id': id, 'name': id},
);

void main() {
  late TestDatabase db;

  setUp(() async {
    db = TestDatabase();
    addTearDown(db.close);
    // In this order: the queue's `ts` never goes back, so an operation
    // queued after a newer one takes that one's time.
    await db.outbox.enqueue(_op('labels', 'old', _old));
    await db.outbox.enqueue(_op('todos', 'old', _old));
    await db.outbox.enqueue(_op('notes', 'old', _old));
    await db.outbox.enqueue(_op('labels', 'new', _new));
    // Metadata of every operation: an attempt that failed.
    await db.outbox.recordFailures({
      for (final op in await db.outbox.take()) op.opId: 'refused',
    }, countAttempts: false);
  });

  Future<List<String>> queued() async => [
    for (final op in await db.outbox.take()) op.opId,
  ];

  Future<int> metaRows() async =>
      (await db
              .customSelect(
                'SELECT COUNT(*) AS n FROM sync_outbox '
                'WHERE last_error IS NOT NULL',
              )
              .getSingle())
          .read<int>('n');

  test('purgeOutboxOlderThan(kinds:) gives up on the old operations of those '
      'kinds and nothing else, with their metadata', () async {
    final purged = await db.outbox.purgeOlderThan(
      _threshold,
      kinds: const {'labels'},
    );

    expect(purged, 1);
    expect(await queued(), ['todos-old', 'notes-old', 'labels-new']);
    expect(await metaRows(), 3, reason: 'the purged one\'s metadata went too');
  });

  test('several kinds, and no kinds at all', () async {
    expect(
      await db.outbox.purgeOlderThan(_threshold, kinds: const {}),
      0,
      reason: 'an empty set names no kind',
    );
    expect(
      await db.outbox.purgeOlderThan(
        _threshold,
        kinds: const {'labels', 'todos'},
      ),
      2,
    );
    expect(await queued(), ['notes-old', 'labels-new']);
  });

  test('without kinds it purges every kind, as it always did', () async {
    expect(await db.outbox.purgeOlderThan(_threshold), 3);
    expect(await queued(), ['labels-new']);
    expect(await metaRows(), 1);
  });

  test('OutboxService.purgeOlderThan takes kinds too', () async {
    final purged = await OutboxService(db)
        .purgeOlderThan(_threshold, kinds: const {'notes'});

    expect(purged, 1);
    expect(await queued(), ['labels-old', 'todos-old', 'labels-new']);
  });
}
