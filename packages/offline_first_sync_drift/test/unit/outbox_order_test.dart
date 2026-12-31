// The order the outbox is dispatched in is the order the app wrote in —
// whatever the device clock did in between — and an engine that was
// disposed cannot be armed again.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  UpsertOp edit(String opId, String name, DateTime at) => UpsertOp.create(
    kind: _kind,
    id: 'a',
    payloadJson: {'id': 'a', 'name': name},
    opId: opId,
    localTimestamp: at,
    changedFields: const {'name'},
  );

  test('two edits stay in the order they were queued when the clock steps '
      'back between them', () async {
    final noon = DateTime.utc(2026, 5, 1, 12);
    await db.outbox.enqueue(edit('first', 'first', noon));
    // An NTP correction, a time zone fixed by hand: the second edit is
    // stamped half a minute before the first.
    await db.outbox.enqueue(
      edit('second', 'second', noon.subtract(const Duration(seconds: 30))),
    );

    final ops = await db.outbox.take();

    expect(
      ops.map((op) => op.opId),
      equals(['first', 'second']),
      reason:
          'dispatched by timestamp alone, the later edit would be pushed '
          'first and the earlier one would then overwrite it',
    );
    expect(
      ops.last.localTimestamp.isAfter(ops.first.localTimestamp),
      isTrue,
      reason: 'the stored timestamp agrees with the order',
    );
  });

  test('an edit stamped later than everything queued keeps its own '
      'timestamp', () async {
    final noon = DateTime.utc(2026, 5, 1, 12);
    await db.outbox.enqueue(edit('first', 'first', noon));
    final later = noon.add(const Duration(minutes: 5));
    await db.outbox.enqueue(edit('second', 'second', later));

    final ops = await db.outbox.take();

    expect(ops.map((op) => op.opId), equals(['first', 'second']));
    expect(ops.last.localTimestamp, later);
  });

  test('startAuto after dispose throws instead of arming a timer that '
      'would fire into a closed engine', () {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: MockTransport(),
      tables: const [],
    );
    expect(engine.isDisposed, isFalse);

    engine.dispose();

    expect(engine.isDisposed, isTrue);
    expect(engine.startAuto, throwsStateError);
  });
}
