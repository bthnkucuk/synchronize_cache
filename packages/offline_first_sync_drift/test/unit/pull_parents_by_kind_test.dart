import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

final _t1 = DateTime.utc(2026, 5, 1, 10);
final _t2 = DateTime.utc(2026, 5, 1, 11);

final class _OrderedPullTransport implements TransportAdapter {
  final List<String> pullOrder = [];
  PullPage Function(String kind, DateTime updatedSince)? onPull;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pullOrder.add(kind);
    return onPull?.call(kind, updatedSince) ?? const PullPage(items: []);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(opId: op.opId, result: const PushSuccess()),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

List<SyncableTable<dynamic>> _tables(TestDatabase db) => [
  // Intentionally register child ('cards') before parent ('items') and
  // grandchild ('scoped') first so ordering must come from pullParentsByKind.
  SyncableTable<ScopedItem>(
    kind: 'scoped',
    table: db.scopedItems,
    fromJson: ScopedItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  ),
  SyncableTable<Card>(
    kind: 'cards',
    table: db.cards,
    fromJson: Card.fromJson,
    toJson: (card) => card.toJson(),
    toInsertable: (card) => card.toInsertable(),
    getId: (card) => card.id,
    getUpdatedAt: (card) => card.updatedAt,
  ),
  SyncableTable<TestItem>(
    kind: 'items',
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  ),
];

void main() {
  group('SyncConfig.pullParentsByKind', () {
    for (final batchMultiKindSync in const [false, true]) {
      test(
        'normal sync() (batchMultiKindSync: $batchMultiKindSync) pulls logical '
        'parents before children and skips descendants without advancing '
        'their cursors when a parent fails',
        () async {
          final db = TestDatabase(NativeDatabase.memory());
          addTearDown(db.close);
          final transport = _OrderedPullTransport();
          final engine = SyncEngine<TestDatabase>(
            db: db,
            transport: transport,
            tables: _tables(db),
            config: SyncConfig(
              batchMultiKindSync: batchMultiKindSync,
              pullParentsByKind: const {
                'cards': {'items'},
                'scoped': {'cards'},
              },
            ),
          );
          addTearDown(engine.dispose);

          // Establish baseline cursors with a clean initial sync.
          transport.onPull = (kind, _) => switch (kind) {
            'items' => PullPage(
              items: [
                {
                  'id': 'i1',
                  'name': 'Item 1',
                  'updated_at': _t1.toIso8601String(),
                },
              ],
            ),
            'cards' => PullPage(
              items: [
                {
                  'id': 'c1',
                  'title': 'Card 1',
                  'updated_at': _t1.toIso8601String(),
                },
              ],
            ),
            'scoped' => PullPage(
              items: [
                {
                  'id': 's1',
                  'scope': 'default',
                  'name': 'Scoped 1',
                  'updated_at': _t1.toIso8601String(),
                },
              ],
            ),
            _ => const PullPage(items: []),
          };

          await engine.sync();
          expect(transport.pullOrder, ['items', 'cards', 'scoped']);
          expect((await db.getCursor('cards'))?.ts, _t1);
          expect((await db.getCursor('scoped'))?.ts, _t1);

          // Now fail the root parent ('items') with 503 during incremental sync.
          transport.pullOrder.clear();
          transport.onPull = (kind, _) {
            if (kind == 'items') {
              throw TransportException.httpError(503, 'Service Unavailable');
            }
            return PullPage(
              items: [
                {
                  'id': 'c2',
                  'title': 'Card 2',
                  'updated_at': _t2.toIso8601String(),
                },
              ],
            );
          };

          await expectLater(
            engine.sync(),
            throwsA(
              isA<TransportException>().having(
                (e) => e.statusCode,
                'status',
                503,
              ),
            ),
          );

          // Neither 'cards' nor transitive grandchild 'scoped' was pulled, and
          // both cursors remained at _t1.
          expect(transport.pullOrder, ['items']);
          expect((await db.getCursor('cards'))?.ts, _t1);
          expect((await db.getCursor('scoped'))?.ts, _t1);
        },
      );
    }

    test('fullResyncRun() orders logical parents first and skips dependent '
        'children with untouched cursors when parent returns 503', () async {
      final db = TestDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _OrderedPullTransport();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: _tables(db),
        config: const SyncConfig(
          pullParentsByKind: {
            'cards': {'items'},
            'scoped': {'cards'},
          },
        ),
      );
      addTearDown(engine.dispose);

      // Fail 'items'; independent kinds are absent so both children must skip.
      transport.onPull = (kind, _) {
        if (kind == 'items') {
          throw TransportException.httpError(503, 'Service Unavailable');
        }
        return PullPage(
          items: [
            {
              'id': 'c1',
              'title': 'Card 1',
              'updated_at': _t2.toIso8601String(),
            },
          ],
        );
      };

      await expectLater(
        engine.fullResyncRun(),
        throwsA(
          isA<TransportException>().having((e) => e.statusCode, 'status', 503),
        ),
      );

      expect(transport.pullOrder, ['items']);
      expect(await db.getCursor('cards'), isNull);
      expect(await db.getCursor('scoped'), isNull);

      // Next sync resumes the full resync cleanly in parent-before-child order.
      transport.pullOrder.clear();
      transport.onPull = (kind, _) => switch (kind) {
        'items' => PullPage(
          items: [
            {'id': 'i1', 'name': 'Item 1', 'updated_at': _t2.toIso8601String()},
          ],
        ),
        'cards' => PullPage(
          items: [
            {
              'id': 'c1',
              'title': 'Card 1',
              'updated_at': _t2.toIso8601String(),
            },
          ],
        ),
        'scoped' => PullPage(
          items: [
            {
              'id': 's1',
              'scope': 'default',
              'name': 'Scoped 1',
              'updated_at': _t2.toIso8601String(),
            },
          ],
        ),
        _ => const PullPage(items: []),
      };

      final res = await engine.syncRun();
      expect(res.pull.pulled, 3);
      expect(transport.pullOrder, ['items', 'cards', 'scoped']);
      expect((await db.getCursor('cards'))?.ts, _t2);
      expect((await db.getCursor('scoped'))?.ts, _t2);
    });

    test('partial pullKinds respects transitive ancestor failure when '
        'intermediate kind is omitted', () async {
      final db = TestDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _OrderedPullTransport();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: _tables(db),
        config: const SyncConfig(
          pullParentsByKind: {
            'cards': {'items'},
            'scoped': {'cards'},
          },
        ),
      );
      addTearDown(engine.dispose);

      // Complete initial full resync first.
      await engine.sync();
      transport.pullOrder.clear();

      // Pull only root ('items') and grandchild ('scoped'), omitting 'cards'.
      transport.onPull = (kind, _) {
        if (kind == 'items') {
          throw TransportException.httpError(503, 'Service Unavailable');
        }
        return PullPage(
          items: [
            {
              'id': 's2',
              'scope': 'default',
              'name': 'Scoped 2',
              'updated_at': _t2.toIso8601String(),
            },
          ],
        );
      };

      await expectLater(
        engine.sync(pullKinds: const {'scoped', 'items'}, pushKinds: const {}),
        throwsA(
          isA<TransportException>().having((e) => e.statusCode, 'status', 503),
        ),
      );
      expect(transport.pullOrder, ['items']);
      expect(await db.getCursor('scoped'), isNull);
    });

    test('combines with pullBlockedByOutboxKinds transitively', () async {
      final db = TestDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _OrderedPullTransport();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: _tables(db),
        outboxOnlyKinds: const {'item_events'},
        config: const SyncConfig(
          pullParentsByKind: {
            'cards': {'items'},
            'scoped': {'cards'},
          },
          pullBlockedByOutboxKinds: {
            'items': {'item_events'},
          },
        ),
      );
      addTearDown(engine.dispose);

      await engine.sync();
      transport.pullOrder.clear();

      await db.enqueue(
        UpsertOp(
          opId: 'ev-1',
          kind: 'item_events',
          id: 'e1',
          localTimestamp: _t2,
          payloadJson: const {'id': 'e1'},
        ),
      );

      // Pulling 'scoped' alone is transitively blocked via items -> cards -> scoped.
      await engine.sync(pushKinds: const {}, pullKinds: const {'scoped'});
      expect(transport.pullOrder, isEmpty);
    });

    test('breaks cycles and ignores self-loops across full resync and '
        'incremental sync without dropping kinds', () async {
      final db = TestDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _OrderedPullTransport();
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: transport,
        tables: _tables(db),
        config: const SyncConfig(
          pullParentsByKind: {
            'cards': {'items'},
            'items': {'cards'},
            'scoped': {'scoped'},
          },
        ),
      );
      addTearDown(engine.dispose);

      // Initial full resync must terminate and pull every registered kind once.
      await engine.sync();
      expect(transport.pullOrder.toSet(), {'items', 'cards', 'scoped'});
      expect(transport.pullOrder, hasLength(3));

      // Incremental sync must also terminate and pull every registered kind once.
      transport.pullOrder.clear();
      await engine.sync();
      expect(transport.pullOrder.toSet(), {'items', 'cards', 'scoped'});
      expect(transport.pullOrder, hasLength(3));
    });
  });
}
