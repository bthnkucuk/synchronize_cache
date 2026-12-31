// The outbox must carry the version an op was based on exactly as the app
// supplied it: servers compare `_baseUpdatedAt` with their `updated_at` for
// equality, so any precision loss turns into a spurious conflict.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

/// `baseUpdatedAt` lives on the two concrete op types, not on [Op].
DateTime? baseOf(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
  DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
};

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  UpsertOp upsert(
    String opId,
    String id, {
    DateTime? base,
    DateTime? at,
    String kind = 'test_item',
  }) => UpsertOp(
    opId: opId,
    kind: kind,
    id: id,
    localTimestamp: at ?? DateTime.utc(2026, 4, 1, 10),
    baseUpdatedAt: base,
    payloadJson: {'id': id, 'name': opId},
  );

  group('base version precision', () {
    final precise = DateTime.utc(2026, 4, 1, 10, 0, 0, 123, 456);

    test('an upsert keeps the microseconds of its base version', () async {
      await db.outbox.enqueue(upsert('op-1', 'a', base: precise));

      final op = (await db.outbox.take()).single as UpsertOp;
      expect(op.baseUpdatedAt, precise);
      expect(op.baseUpdatedAt!.isUtc, isTrue);
    });

    test('a delete keeps the microseconds of its base version', () async {
      await db.outbox.enqueue(
        DeleteOp(
          opId: 'op-1',
          kind: 'test_item',
          id: 'a',
          localTimestamp: DateTime.utc(2026, 4, 1, 10),
          baseUpdatedAt: precise,
        ),
      );

      expect(baseOf((await db.outbox.take()).single), precise);
    });

    test('a non-UTC base is stored as the same instant', () async {
      await db.outbox.enqueue(upsert('op-1', 'a', base: precise.toLocal()));

      final stored = baseOf((await db.outbox.take()).single)!;
      expect(stored.isAtSameMomentAs(precise), isTrue);
    });

    test('rows written by older versions (milliseconds) still decode', () async {
      final legacy = DateTime.utc(2026, 4, 1, 10, 0, 0, 123);
      await db.customStatement(
        'INSERT INTO sync_outbox '
        '(op_id, kind, entity_id, op, payload, ts, try_count, base_updated_at) '
        "VALUES ('legacy', 'test_item', 'a', 'upsert', '{}', ?, 0, ?)",
        [legacy.millisecondsSinceEpoch, legacy.millisecondsSinceEpoch],
      );

      expect(baseOf((await db.outbox.take()).single), legacy);
    });

    test('a null base stays null', () async {
      await db.outbox.enqueue(upsert('op-1', 'a'));

      expect(baseOf((await db.outbox.take()).single), isNull);
    });
  });

  group('OutboxService.rebaseAll', () {
    final oldVersion = DateTime.utc(2026, 4, 1, 10);
    final newVersion = DateTime.utc(2026, 4, 1, 10, 0, 5, 678, 901);

    test('re-bases every queued op of that entity, and only those', () async {
      await db.outbox.enqueue(upsert('a-1', 'a', base: oldVersion));
      await db.outbox.enqueue(upsert('a-2', 'a', base: oldVersion));
      await db.outbox.enqueue(upsert('b-1', 'b', base: oldVersion));
      await db.outbox.enqueue(
        upsert('other-kind', 'a', base: oldVersion, kind: 'other_kind'),
      );

      final changed = await db.outbox.rebaseAll({
        ('test_item', 'a'): newVersion,
      });

      expect(changed, 2);
      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {
        'a-1': newVersion,
        'a-2': newVersion,
        'b-1': oldVersion,
        'other-kind': oldVersion,
      });
    });

    test('never invents a base for an op that has none', () async {
      // A null base means "create, fail if it exists" to the server.
      await db.outbox.enqueue(upsert('create', 'a'));
      await db.outbox.enqueue(upsert('edit', 'a', base: oldVersion));

      await db.outbox.rebaseAll({('test_item', 'a'): newVersion});

      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {'create': null, 'edit': newVersion});
    });
  });

  // An edit made after the row's queued operation was taken by a push (and
  // failed) is an operation of its own. Its app bases it on the local row,
  // whose `updated_at` is that earlier edit's own write time — a version the
  // server never had (QA F13: "based on the server version of 17:22:02",
  // every write at 17:22:02 refused). What the device knows of the server is
  // the queued operation's base; every operation of a row waits on it, and
  // the push re-bases them all together.
  group('the base of an operation queued behind another of its row', () {
    final server = DateTime.utc(2026, 4, 1, 9, 0, 0, 0, 123);
    final ownWrite = DateTime.utc(2026, 4, 1, 10);

    test('is the base of the one queued before it, not the app\'s', () async {
      await db.outbox.enqueue(upsert('first', 'a', base: server));
      await db.outbox.enqueue(upsert('second', 'a', base: ownWrite));

      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {'first': server, 'second': server});
    });

    test('also for a delete, and also through enqueueCoalescing', () async {
      await db.outbox.enqueue(upsert('taken', 'a', base: server));
      await db.outbox.markTaken(['taken']);
      await db.outbox.enqueueCoalescing(upsert('edit', 'a', base: ownWrite));
      await db.outbox.enqueue(
        DeleteOp(
          opId: 'delete',
          kind: 'test_item',
          id: 'a',
          localTimestamp: DateTime.utc(2026, 4, 1, 11),
          baseUpdatedAt: ownWrite,
        ),
      );

      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {'taken': server, 'edit': server, 'delete': server});
    });

    test('behind a creation, which has none, is the app\'s: the push of the '
        'creation re-bases it', () async {
      await db.outbox.enqueue(upsert('create', 'a'));
      await db.outbox.enqueue(upsert('edit', 'a', base: ownWrite));

      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {'create': null, 'edit': ownWrite});
    });

    test('is none when the app gave none: a delete without a base stays '
        'unconditional', () async {
      await db.outbox.enqueue(upsert('edit', 'a', base: server));
      await db.outbox.enqueue(
        DeleteOp(
          opId: 'delete',
          kind: 'test_item',
          id: 'a',
          localTimestamp: DateTime.utc(2026, 4, 1, 11),
        ),
      );

      expect(baseOf((await db.outbox.take()).last), isNull);
    });

    test('is the app\'s for the first operation of a row, and for a row of '
        'another kind or id', () async {
      await db.outbox.enqueue(upsert('a', 'a', base: server));
      await db.outbox.enqueue(upsert('b', 'b', base: ownWrite));
      await db.outbox.enqueue(
        upsert('other', 'a', base: ownWrite, kind: 'other_kind'),
      );

      final bases = {
        for (final op in await db.outbox.take()) op.opId: baseOf(op),
      };
      expect(bases, {'a': server, 'b': ownWrite, 'other': ownWrite});
    });

    test('an operation queued again under its own id keeps the base it is '
        'given', () async {
      await db.outbox.enqueue(upsert('first', 'a', base: server));
      await db.outbox.enqueue(upsert('first', 'a', base: ownWrite));

      expect(baseOf((await db.outbox.take()).single), ownWrite);
    });
  });

  group('outbox order', () {
    test(
      'ops enqueued within the same millisecond keep insertion order',
      () async {
        // `ORDER BY ts` alone leaves ties unordered; two edits of one entity
        // in the same millisecond could be pushed newest-first.
        final at = DateTime.utc(2026, 4, 1, 10);
        for (final opId in ['op-c', 'op-a', 'op-d', 'op-b']) {
          await db.outbox.enqueue(upsert(opId, 'a', at: at));
        }

        final order = (await db.outbox.take()).map((op) => op.opId).toList();
        expect(order, ['op-c', 'op-a', 'op-d', 'op-b']);
      },
    );
  });
}
