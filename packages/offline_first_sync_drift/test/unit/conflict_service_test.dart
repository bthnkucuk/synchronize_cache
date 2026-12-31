import 'dart:async';

import 'package:drift/drift.dart' show Insertable;
import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart' hide isNull, isNotNull;

import '../fixtures/test_database.dart';
import '../fixtures/versioned_server.dart';

// Behavioral tests for ConflictService that complement
// conflict_service_types_test.dart (which only covers value types).
//
// Strategy: real in-memory drift database (so insertOnConflictUpdate works
// for AcceptServer / AcceptMerged paths) + mocktail TransportAdapter (so we
// can shape forcePush results for AcceptClient/AcceptMerged retry loops).

class _MockTransport extends Mock implements TransportAdapter {}

UpsertOp _upsert({
  String id = 'item-1',
  String kind = 'test_item',
  Map<String, Object?>? payload,
  DateTime? localTimestamp,
  Set<String>? changedFields,
}) => UpsertOp(
  opId: 'op-$id',
  kind: kind,
  id: id,
  localTimestamp: localTimestamp ?? DateTime.utc(2024, 6, 1, 12),
  payloadJson:
      payload ??
      <String, Object?>{
        'id': id,
        'updated_at': '2024-06-01T12:00:00.000Z',
        'name': 'Local',
      },
  changedFields: changedFields,
);

DeleteOp _delete({String id = 'item-1', String kind = 'test_item'}) => DeleteOp(
  opId: 'op-del-$id',
  kind: kind,
  id: id,
  localTimestamp: DateTime.utc(2024, 6, 1),
);

PushResult _success(Op op) => const PushSuccess();

PushConflict _conflict({
  Map<String, Object?>? serverData,
  DateTime? serverTimestamp,
}) => PushConflict(
  serverData:
      serverData ??
      {
        'id': 'item-1',
        'updated_at': '2024-06-02T10:00:00.000Z',
        'name': 'Server',
      },
  serverTimestamp: serverTimestamp ?? DateTime.utc(2024, 6, 2, 10),
);

void main() {
  setUpAll(() {
    registerFallbackValue(_upsert());
    registerFallbackValue(<Op>[]);
  });

  late TestDatabase db;
  late _MockTransport transport;
  late StreamController<SyncEvent> events;
  late SyncableTable<TestItem> testItemTable;
  late Map<String, SyncableTable<dynamic>> tables;

  setUp(() {
    db = TestDatabase();
    transport = _MockTransport();
    events = StreamController<SyncEvent>.broadcast();
    testItemTable = SyncableTable<TestItem>(
      kind: 'test_item',
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (e) => e.toJson(),
      toInsertable: (e) => e.toInsertable(),
      getId: (e) => e.id,
    );
    tables = {'test_item': testItemTable};
  });

  tearDown(() async {
    await db.close();
    await events.close();
  });

  /// Answers every op of every `push` — the write of a resolution, based on
  /// the server's version — with what [result] says; the ops it was sent.
  List<Op> answerPushes([PushResult Function(Op op) result = _success]) {
    final sent = <Op>[];
    when(() => transport.push(any())).thenAnswer((call) async {
      final ops = call.positionalArguments.first as List<Op>;
      sent.addAll(ops);
      return BatchPushResult(
        results: [
          for (final op in ops) OpPushResult(opId: op.opId, result: result(op)),
        ],
      );
    });
    return sent;
  }

  ConflictService buildService({
    SyncConfig? config,
    Map<String, TableConflictConfig>? tableConfigs,
  }) => ConflictService(
    transport: transport,
    tables: tables,
    config: config ?? const SyncConfig(),
    tableConflictConfigs: tableConfigs ?? const {},
    events: events,
  );

  group('strategy: serverWins', () {
    test('writes server data to local and resolves true', () async {
      final captured = <SyncEvent>[];
      final sub = events.stream.listen(captured.add);
      final service = buildService(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );

      final op = _upsert();
      final conflict = _conflict();

      final result = await service.resolve(op, conflict);

      expect(result, isA<ConflictResolved>());
      final resolved = result as ConflictResolved;
      expect(resolved.resultData, equals(conflict.serverData));
      // ConflictService returns the parsed server row for PushService to write.
      expect(resolved.writeBackRow != null, isTrue);
      await db
          .into(db.testItems)
          .insertOnConflictUpdate(
            resolved.writeBackRow! as Insertable<TestItem>,
          );
      final rows = await db.select(db.testItems).get();
      expect(rows, hasLength(1));
      expect(rows.first.name, 'Server');

      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(captured.whereType<ConflictDetectedEvent>(), hasLength(1));
      expect(captured.whereType<ConflictResolvedEvent>(), hasLength(1));
      verifyNever(() => transport.forcePush(any()));
    });
  });

  group('strategy: clientWins', () {
    test('force-pushes op and resolves true on success', () async {
      when(() => transport.forcePush(any()))
          .thenAnswer((_) async => const PushSuccess());

      final service = buildService(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.clientWins),
      );

      final op = _upsert();
      final result = await service.resolve(op, _conflict());

      expect(result.resolved, isTrue);
      expect(result.resultData, equals(op.payloadJson));
      verify(() => transport.forcePush(op)).called(1);
    });

    test('retries up to maxConflictRetries on repeat conflicts', () async {
      when(() => transport.forcePush(any()))
          .thenAnswer((_) async => _conflict());

      final service = buildService(
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.clientWins,
          maxConflictRetries: 3,
          conflictRetryDelay: Duration(milliseconds: 1),
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);
      expect(result.resultData, equals(null));
      verify(() => transport.forcePush(any())).called(3);
    });

    test('returns unresolved on PushError without retrying', () async {
      when(() => transport.forcePush(any()))
          .thenAnswer((_) async => const PushError('nope'));

      final service = buildService(
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.clientWins,
          maxConflictRetries: 5,
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);
      verify(() => transport.forcePush(any())).called(1);
    });

    test('returns unresolved on PushNotFound', () async {
      when(() => transport.forcePush(any()))
          .thenAnswer((_) async => const PushNotFound());

      final service = buildService(
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.clientWins,
          maxConflictRetries: 5,
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);
      verify(() => transport.forcePush(any())).called(1);
    });
  });

  group('strategy: lastWriteWins', () {
    test('accepts client when local timestamp is newer: the edit goes out '
        'based on the server\'s version', () async {
      final sent = answerPushes();

      final service = buildService(
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.lastWriteWins,
        ),
      );

      final op = _upsert(localTimestamp: DateTime.utc(2024, 12, 31));
      final conflict = _conflict(serverTimestamp: DateTime.utc(2024, 1, 1));

      final result = await service.resolve(op, conflict);

      expect(result.resolved, isTrue);
      final write = sent.single as UpsertOp;
      expect(write.payloadJson, op.payloadJson);
      expect(write.baseUpdatedAt, DateTime.utc(2024, 6, 2, 10));
      verifyNever(() => transport.forcePush(any()));
    });

    test('accepts server when server timestamp is newer or equal', () async {
      final service = buildService(
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.lastWriteWins,
        ),
      );

      final op = _upsert(localTimestamp: DateTime.utc(2024, 1, 1));
      final conflict = _conflict(serverTimestamp: DateTime.utc(2024, 12, 31));

      final result = await service.resolve(op, conflict);

      expect(result.resolved, isTrue);
      // serverWins path → no forcePush.
      verifyNever(() => transport.forcePush(any()));
      expect(result.resultData, equals(conflict.serverData));
    });
  });

  group('strategy: merge', () {
    test('uses global mergeFunction, pushes merged data', () async {
      final sent = answerPushes();

      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.merge,
          mergeFunction: (l, s) => {...s, ...l, 'extra': 'merged'},
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isTrue);
      expect(result.resultData!['extra'], 'merged');
      expect((sent.single as UpsertOp).payloadJson['extra'], 'merged');
      verifyNever(() => transport.forcePush(any()));
    });

    test(
      'falls back to ConflictUtils.defaultMerge when no merge function set',
      () async {
        answerPushes();

        final service = buildService(
          config: const SyncConfig(conflictStrategy: ConflictStrategy.merge),
        );

        final result = await service.resolve(_upsert(), _conflict());

        expect(result.resolved, isTrue);
        // defaultMerge: server + non-null local overrides; local name='Local'
        // should win.
        expect(result.resultData!['name'], 'Local');
      },
    );

    test('per-table merge config overrides global', () async {
      answerPushes();

      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.merge,
          mergeFunction: (l, s) => {'src': 'global'},
        ),
        tableConfigs: {
          'test_item': TableConflictConfig(
            strategy: ConflictStrategy.merge,
            mergeFunction: (l, s) => {
              'id': 'item-1',
              'updated_at': '2024-06-03T00:00:00.000Z',
              'name': 'PerTable',
              'src': 'per-table',
            },
          ),
        },
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isTrue);
      expect(result.resultData!['src'], 'per-table');
    });

    test('returns unresolved if the record keeps changing: '
        'maxConflictRetries rounds', () async {
      var version = DateTime.utc(2024, 6, 2, 10);
      final sent = answerPushes((_) {
        version = version.add(const Duration(seconds: 1));
        return _conflict(
          serverData: {
            'id': 'item-1',
            'updated_at': version.toIso8601String(),
            'name': 'Server',
          },
          serverTimestamp: version,
        );
      });

      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.merge,
          mergeFunction: (l, s) => {'merged': true},
          maxConflictRetries: 2,
          conflictRetryDelay: const Duration(milliseconds: 1),
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);
      expect(sent, hasLength(2));
      verifyNever(() => transport.forcePush(any()));
    });

    test('a conflicting delete keeps the server version instead of staying '
        'unresolved forever', () async {
      var merges = 0;
      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.merge,
          mergeFunction: (l, s) {
            merges++;
            return {'x': 1};
          },
        ),
      );

      final result = await service.resolve(_delete(), _conflict());

      // There is no local data to merge and no merged delete to push.
      expect(merges, 0);
      expect(result.resolved, isTrue);
      expect(result.serverData, _conflict().serverData);
      verifyNever(() => transport.forcePush(any()));
    });
  });

  group('strategy: manual', () {
    test('emits ConflictUnresolvedEvent and defers when no resolver', () async {
      final captured = <SyncEvent>[];
      final sub = events.stream.listen(captured.add);

      final service = buildService(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.manual),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);

      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(captured.whereType<ConflictUnresolvedEvent>(), isNotEmpty);
    });

    test('calls global resolver and applies AcceptServer', () async {
      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (c) async => const AcceptServer(),
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result, isA<ConflictResolved>());
      final resolved = result as ConflictResolved;
      expect(resolved.writeBackRow != null, isTrue);
      await db
          .into(db.testItems)
          .insertOnConflictUpdate(
            resolved.writeBackRow! as Insertable<TestItem>,
          );
      final rows = await db.select(db.testItems).get();
      expect(rows.first.name, 'Server');
    });

    test('per-table resolver overrides global, can DiscardOperation', () async {
      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (c) async => const AcceptServer(),
        ),
        tableConfigs: {
          'test_item': TableConflictConfig(
            strategy: ConflictStrategy.manual,
            resolver: (c) async => const DiscardOperation(),
          ),
        },
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isTrue);
      // No data of its own, no transport call.
      expect(result.resultData, equals(null));
      verifyNever(() => transport.forcePush(any()));
      // The dropped operation's effect goes with it: the row becomes the
      // server's version, which later operations of the row are based on.
      final resolved = result as ConflictResolved;
      expect(resolved.writeBackRow != null, isTrue);
      await db
          .into(db.testItems)
          .insertOnConflictUpdate(
            resolved.writeBackRow! as Insertable<TestItem>,
          );
      final rows = await db.select(db.testItems).get();
      expect(rows.single.name, 'Server');
      expect(resolved.serverData, _conflict().serverData);
    });

    test(
      'DiscardOperation leaves a row with a later operation queued alone and '
      'rebases the later op onto the server row',
      () async {
        final serverTs = DateTime.utc(2024, 6, 1, 12, 30);
        final serverRow = {
          'id': 'item-1',
          'updated_at': serverTs.toIso8601String(),
          'name': 'Server',
        };
        // Local row already reflects the user's later queued edit.
        await db
            .into(db.testItems)
            .insert(
              TestItem(
                id: 'item-1',
                updatedAt: DateTime.utc(2024, 6, 1, 13),
                name: 'Later',
              ).toInsertable(),
            );
        await db.outbox.enqueue(
          UpsertOp(
            opId: 'op-1',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: DateTime.utc(2024, 6, 1, 12),
            payloadJson: const {
              'id': 'item-1',
              'updated_at': '2024-06-01T12:00:00.000Z',
              'name': 'Earlier',
            },
            baseUpdatedAt: DateTime.utc(2024, 6, 1),
            changedFields: const {'name'},
          ),
        );
        await db.outbox.enqueue(
          UpsertOp(
            opId: 'op-later',
            kind: 'test_item',
            id: 'item-1',
            localTimestamp: DateTime.utc(2024, 6, 1, 13),
            payloadJson: const {
              'id': 'item-1',
              'updated_at': '2024-06-01T13:00:00.000Z',
              'name': 'Later',
            },
            baseUpdatedAt: DateTime.utc(2024, 6, 1),
            changedFields: const {'name'},
          ),
        );

        var pushCall = 0;
        when(() => transport.push(any())).thenAnswer((invocation) async {
          final ops = invocation.positionalArguments.first as List<Op>;
          pushCall++;
          if (pushCall == 1) {
            return BatchPushResult(
              results: [
                OpPushResult(
                  opId: ops.single.opId,
                  result: PushConflict(
                    serverData: serverRow,
                    serverTimestamp: serverTs,
                  ),
                ),
              ],
            );
          }
          // Keep op-later queued after checking it arrives rebased.
          return BatchPushResult(
            results: [
              OpPushResult(
                opId: ops.single.opId,
                result: const PushError(NetworkException('stop after op-1')),
              ),
            ],
          );
        });

        final config = SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (c) async => const DiscardOperation(),
        );
        final conflictService = buildService(config: config);
        final pushService = PushService(
          db: db,
          outbox: db.outbox,
          transport: transport,
          conflictService: conflictService,
          tables: tables,
          ownKinds: const {'test_item'},
          config: config,
          events: events,
        );

        final stats = await pushService.pushAll();
        expect(stats.conflictsResolved, 1);

        // Local row kept the later edit rather than being overwritten with 'Server'.
        final rows = await db.select(db.testItems).get();
        expect(rows.single.name, 'Later');

        // And the later op was rebased onto the server's version.
        final remaining = (await db.outbox.take()).single as UpsertOp;
        expect(remaining.opId, 'op-later');
        expect(remaining.baseUpdatedAt, serverTs);
        expect(remaining.payloadJson['name'], 'Later');
      },
    );

    test('resolver returning DeferResolution leaves unresolved', () async {
      final service = buildService(
        config: SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (c) async => const DeferResolution(),
        ),
      );

      final result = await service.resolve(_upsert(), _conflict());

      expect(result.resolved, isFalse);
    });

    test(
      "a resolver's DeferResolution stays unresolved and deferred",
      () async {
        final service = buildService(
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (c) async => const DeferResolution(),
          ),
        );

        final result = await service.resolve(_upsert(), _conflict());

        expect(result.resolved, isFalse);
        expect(result.resolution, isA<DeferResolution>());
      },
    );
  });

  group('strategy: autoPreserve', () {
    test(
      'merges local and server, pushes the merge, emits DataMergedEvent',
      () async {
        answerPushes();

        final captured = <SyncEvent>[];
        final sub = events.stream.listen(captured.add);

        final service = buildService(
          config: const SyncConfig(
            conflictStrategy: ConflictStrategy.autoPreserve,
          ),
        );

        final op = _upsert(
          payload: {
            'id': 'item-1',
            'updated_at': '2024-06-01T12:00:00.000Z',
            'name': 'Local',
            'note': 'client-side',
          },
          changedFields: {'note'},
        );

        final result = await service.resolve(op, _conflict());

        expect(result.resolved, isTrue);
        expect(result.resultData!['note'], 'client-side');

        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(captured.whereType<DataMergedEvent>(), hasLength(1));
      },
    );
  });

  // A merge is announced whatever made it: the `merge` strategy, a
  // resolver's `AcceptMerged`, or `autoPreserve` — which used to be the only
  // one (the docs app's sync log derived the others from
  // `ConflictResolvedEvent.resultData`).
  group('DataMergedEvent', () {
    Future<List<DataMergedEvent>> mergesOf(
      ConflictService service,
      Op op,
    ) async {
      final captured = <SyncEvent>[];
      final sub = events.stream.listen(captured.add);
      answerPushes();
      await service.resolve(op, _conflict());
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      return captured.whereType<DataMergedEvent>().toList();
    }

    final local = _upsert(
      payload: {
        'id': 'item-1',
        'updated_at': '2024-06-01T12:00:00.000Z',
        'name': 'Local',
        'note': 'mine',
      },
      changedFields: {'note'},
    );

    test('for the merge strategy, naming the fields each side gave', () async {
      final merges = await mergesOf(
        buildService(
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.merge,
            mergeFunction: (local, server) => {
              ...server,
              'note': local['note'],
            },
          ),
        ),
        local,
      );

      expect(merges, hasLength(1));
      final merge = merges.single;
      expect(merge.kind, 'test_item');
      expect(merge.entityId, 'item-1');
      expect(merge.localFields, {'note'});
      expect(merge.serverFields, {'name', 'updated_at'});
      expect(merge.mergedData['note'], 'mine');
      expect(merge.mergedData['name'], 'Server');
    });

    test('for a resolver\'s AcceptMerged, with its MergeInfo when it gives '
        'one', () async {
      final computed = await mergesOf(
        buildService(
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (c) async =>
                AcceptMerged({...c.serverData, 'note': 'mine'}),
          ),
        ),
        local,
      );
      expect(computed.single.localFields, {'note'});

      final given = await mergesOf(
        buildService(
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (c) async => AcceptMerged(
              {...c.serverData, 'note': 'mine'},
              mergeInfo: const MergeInfo(
                localFields: {'note'},
                serverFields: {'name'},
              ),
            ),
          ),
        ),
        local,
      );
      expect(given.single.localFields, {'note'});
      expect(given.single.serverFields, {'name'});
    });

    test('once for autoPreserve', () async {
      final merges = await mergesOf(
        buildService(
          config: const SyncConfig(
            conflictStrategy: ConflictStrategy.autoPreserve,
          ),
        ),
        local,
      );
      expect(merges, hasLength(1));
      expect(merges.single.localFields, contains('note'));
    });

    test('not for a delete, which nothing is merged into', () async {
      final merges = await mergesOf(
        buildService(
          config: SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (c) async => AcceptMerged({...c.serverData}),
          ),
        ),
        _delete(),
      );
      expect(merges, isEmpty);
    });
  });

  // `TableConflictConfig.timestampField` names a field of the record that
  // decides lastWriteWins, instead of the operation's time and the server's
  // version. Declared and documented "reserved" for a long time, it was
  // never read.
  group('lastWriteWins by a field of the record', () {
    ConflictService lww(String? field) => buildService(
      tableConfigs: {
        'test_item': TableConflictConfig(
          strategy: ConflictStrategy.lastWriteWins,
          timestampField: field,
        ),
      },
    );

    // Queued late (13:00), but the record says it was edited at 09:00; the
    // server's version is from 10:00 and says it was edited at 09:30.
    final op = _upsert(
      localTimestamp: DateTime.utc(2024, 6, 2, 13),
      payload: {
        'id': 'item-1',
        'updated_at': '2024-06-01T12:00:00.000Z',
        'name': 'Local',
        'edited_at': '2024-06-02T09:00:00.000Z',
      },
    );
    final conflict = _conflict(
      serverData: {
        'id': 'item-1',
        'updated_at': '2024-06-02T10:00:00.000Z',
        'name': 'Server',
        'edited_at': '2024-06-02T09:30:00.000Z',
      },
      serverTimestamp: DateTime.utc(2024, 6, 2, 10),
    );

    test('without one the operation\'s time and the server\'s version '
        'decide', () async {
      answerPushes();
      final result = await lww(null).resolve(op, conflict);
      expect(result.resolution, isA<AcceptClient>());
    });

    test('with one, its two values decide', () async {
      final result = await lww('edited_at').resolve(op, conflict);
      expect(result.resolution, isA<AcceptServer>());
    });

    test('a side without a readable value falls back to the times', () async {
      answerPushes();
      final result = await lww('reviewed_at').resolve(op, conflict);
      expect(result.resolution, isA<AcceptClient>());
    });

    test('it is null unless set', () {
      expect(const TableConflictConfig().timestampField, equals(null));
    });
  });

  // F-4 of the edge-case round (2026-10-02), C-3 of the core review
  // (2026-09-27): a resolution was a forced push without a version, so a
  // write another device made between the 409 and the resolution — another
  // device's resolution of the same conflict, a dialog answered later — was
  // written over unseen. A resolution is a push conditional on the version
  // of the record it was made against now, and a newer record is resolved
  // against again: `maxConflictRetries` rounds at most.
  group('a resolution is a push based on the record it was made against', () {
    late VersionedServer server;
    late List<SyncEvent> captured;
    late StreamSubscription<SyncEvent> sub;

    setUp(() {
      server = VersionedServer();
      captured = [];
      sub = events.stream.listen(captured.add);
    });

    tearDown(() => sub.cancel());

    ConflictService serviceOn(SyncConfig config) => ConflictService(
      transport: server,
      tables: tables,
      config: config,
      tableConflictConfigs: const {},
      events: events,
    );

    /// What the push of an edit of item-1 met: the record another device
    /// wrote since the edit's base.
    PushConflict conflictWith(Map<String, Object?> fields) {
      final row = server.writeAsAnotherDevice('item-1', fields);
      return PushConflict(
        serverData: row,
        serverTimestamp: server.versionOf('item-1'),
      );
    }

    UpsertOp edit({DateTime? at}) => _upsert(
      payload: {
        'id': 'item-1',
        'updated_at': '2026-05-01T12:00:00.000Z',
        'name': 'Local',
      },
      changedFields: {'name'},
      localTimestamp: at,
    );

    /// Another device writes [fields] while the next [times] pushes are on
    /// their way.
    void writtenMeanwhile(Map<String, Object?> fields, {int times = 1}) {
      var left = times;
      server.onPush = (_) async {
        if (left-- > 0) server.writeAsAnotherDevice('item-1', fields);
      };
    }

    test('autoPreserve: the merge goes out based on the version the conflict '
        'reported, under a key of its own, not forced', () async {
      final conflict = conflictWith({'name': 'Server', 'note': 'theirs'});
      final version = server.versionOf('item-1');

      final result = await serviceOn(const SyncConfig())
          .resolve(edit(), conflict);

      expect(result.resolved, isTrue);
      expect(server.forced, isEmpty);
      final sent = server.batches.single.single as UpsertOp;
      expect(sent.baseUpdatedAt, version);
      expect(sent.opId, startsWith('op-item-1:resolve:'));
      expect(sent.payloadJson, containsPair('name', 'Local'));
      expect(sent.payloadJson, containsPair('note', 'theirs'));
      expect(server.rows['item-1'], containsPair('note', 'theirs'));
      expect(server.rows['item-1'], containsPair('name', 'Local'));
      expect(result.serverData, server.rows['item-1']);
    });

    test('a record written again meanwhile is resolved against again: the '
        'merge keeps what was written meanwhile', () async {
      final conflict = conflictWith({'name': 'Server', 'note': 'theirs'});
      writtenMeanwhile({'note': 'written meanwhile'});

      final result = await serviceOn(const SyncConfig())
          .resolve(edit(), conflict);

      expect(result.resolved, isTrue);
      expect(server.batches, hasLength(2));
      expect(server.forced, isEmpty);
      expect(server.rows['item-1'], containsPair('note', 'written meanwhile'));
      expect(server.rows['item-1'], containsPair('name', 'Local'));
      await Future<void>.delayed(Duration.zero);
      expect(captured.whereType<ConflictDetectedEvent>(), hasLength(2));
      expect(captured.whereType<DataMergedEvent>(), hasLength(2));
      expect(captured.whereType<ConflictResolvedEvent>(), hasLength(1));
      expect(captured.whereType<ConflictUnresolvedEvent>(), isEmpty);
    });

    test('manual: the resolver is asked again, against the newer record — '
        'what another device resolved meanwhile (P43)', () async {
      final asked = <Conflict>[];
      final conflict = conflictWith({'name': 'Server', 'note': 'theirs'});
      writtenMeanwhile({'name': 'Title by A'});

      final result = await serviceOn(
        SyncConfig(
          conflictStrategy: ConflictStrategy.manual,
          conflictResolver: (conflict) async {
            asked.add(conflict);
            return AcceptMerged({
              ...conflict.serverData,
              'name': 'Title by B, who saw ${conflict.serverData['name']}',
            });
          },
        ),
      ).resolve(edit(), conflict);

      expect(result.resolved, isTrue);
      expect(
        [for (final c in asked) c.serverData['name']],
        ['Server', 'Title by A'],
      );
      expect(server.rows['item-1']!['name'], 'Title by B, who saw Title by A');
      expect(server.forced, isEmpty);
    });

    test('a record that keeps changing: maxConflictRetries rounds, then '
        'unresolved and reported — never forced', () async {
      final conflict = conflictWith({'name': 'Server'});
      writtenMeanwhile({'note': 'again'}, times: 100);

      final result = await serviceOn(const SyncConfig())
          .resolve(edit(), conflict);

      expect(result.resolved, isFalse);
      expect(result.resolution, isA<AcceptMerged>());
      expect(server.batches, hasLength(3));
      expect(server.forced, isEmpty);
      expect(server.rows['item-1'], containsPair('name', 'Server'));
      await Future<void>.delayed(Duration.zero);
      expect(captured.whereType<ConflictUnresolvedEvent>(), hasLength(1));
      expect(captured.whereType<ConflictResolvedEvent>(), isEmpty);
    });

    test('maxConflictRetries: 1 is one round', () async {
      final conflict = conflictWith({'name': 'Server'});
      writtenMeanwhile({'note': 'again'}, times: 100);

      final result = await serviceOn(const SyncConfig(maxConflictRetries: 1))
          .resolve(edit(), conflict);

      expect(result.resolved, isFalse);
      expect(server.batches, hasLength(1));
    });

    test(
      'lastWriteWins: an edit later than the record it met goes out on '
      'its version; against a newer write later still, the server wins',
      () async {
        final conflict = conflictWith({'name': 'Server'});
        final editedAt = server
            .versionOf('item-1')
            .add(const Duration(milliseconds: 500));
        // Written a second after the conflict's version: after the edit.
        writtenMeanwhile({'name': 'Written last'});

        final result = await serviceOn(
          const SyncConfig(conflictStrategy: ConflictStrategy.lastWriteWins),
        ).resolve(edit(at: editedAt), conflict);

        expect(result.resolved, isTrue);
        expect(result.resolution, isA<AcceptServer>());
        expect(server.forced, isEmpty);
        expect(server.rows['item-1']!['name'], 'Written last');
        final resolved = result as ConflictResolved;
        expect(resolved.writeBackRow != null, isTrue);
        await db
            .into(db.testItems)
            .insertOnConflictUpdate(
              resolved.writeBackRow! as Insertable<TestItem>,
            );
        final rows = await db.select(db.testItems).get();
        expect(rows.single.name, 'Written last');
      },
    );

    test('clientWins stays a force push: this device\'s version wins over '
        'whatever the server holds', () async {
      final conflict = conflictWith({'name': 'Server'});

      final result = await serviceOn(
        const SyncConfig(conflictStrategy: ConflictStrategy.clientWins),
      ).resolve(edit(), conflict);

      expect(result.resolved, isTrue);
      expect(server.forced, hasLength(1));
      expect(server.batches, isEmpty);
      expect(server.rows['item-1']!['name'], 'Local');
    });

    test('a 409 carrying the very version the resolution was based on — a '
        'server that cannot match its own version as the client sends it '
        'back — is forced, as before', () async {
      final conflict = conflictWith({'name': 'Server', 'note': 'theirs'});
      server.answer = (op) => PushConflict(
        serverData: server.rows['item-1']!,
        serverTimestamp: server.versionOf('item-1'),
      );

      final result = await serviceOn(const SyncConfig())
          .resolve(edit(), conflict);

      expect(result.resolved, isTrue);
      expect(server.batches, hasLength(1));
      expect(server.forced, hasLength(1));
      expect(server.rows['item-1'], containsPair('name', 'Local'));
      expect(server.rows['item-1'], containsPair('note', 'theirs'));
    });

    test('a conflict whose record carries no readable version is forced, as '
        'before: there is nothing to base a push on', () async {
      final row = server.writeAsAnotherDevice('item-1', {'name': 'Server'});
      final conflict = PushConflict(
        serverData: {...row}..remove('updated_at'),
        serverTimestamp: server.versionOf('item-1'),
      );

      final result = await serviceOn(
        const SyncConfig(conflictStrategy: ConflictStrategy.lastWriteWins),
      ).resolve(edit(at: DateTime.utc(2030)), conflict);

      expect(result.resolved, isTrue);
      expect(server.batches, isEmpty);
      expect(server.forced, hasLength(1));
    });

    test('a delete that wins (lastWriteWins) is a delete based on the '
        'record\'s version', () async {
      final conflict = conflictWith({'name': 'Server'});
      final version = server.versionOf('item-1');

      final result =
          await serviceOn(
            const SyncConfig(conflictStrategy: ConflictStrategy.lastWriteWins),
          ).resolve(
            DeleteOp(
              opId: 'op-del-item-1',
              kind: 'test_item',
              id: 'item-1',
              localTimestamp: DateTime.utc(2030),
            ),
            conflict,
          );

      expect(result.resolved, isTrue);
      expect(server.forced, isEmpty);
      final sent = server.batches.single.single as DeleteOp;
      expect(sent.baseUpdatedAt, version);
      expect(sent.opId, startsWith('op-del-item-1:resolve:'));
      expect(server.rows['item-1']!['deleted_at'], isA<String>());
    });

    test('the key of a resolution is the same for the same request — a '
        'retry — and another for another body or base', () async {
      final conflict = conflictWith({'name': 'Server'});
      final keys = <String>[];
      server.answer = (op) {
        keys.add(op.opId);
        return const PushError('lost');
      };
      final service = serviceOn(const SyncConfig());

      await service.resolve(edit(), conflict);
      await service.resolve(edit(), conflict);
      await service.resolve(
        _upsert(
          payload: {
            'id': 'item-1',
            'updated_at': '2026-05-01T12:00:00.000Z',
            'name': 'Local, edited again',
          },
          changedFields: {'name'},
        ),
        conflict,
      );

      expect(keys, hasLength(3));
      expect(keys[1], keys[0]);
      expect(keys[2], isNot(keys[0]));
    });

    test(
      'accepts a synchronous ConflictResolver returning ConflictResolution',
      () async {
        final conflict = conflictWith({'name': 'Server'});
        final service = serviceOn(
          SyncConfig(
            conflictStrategy: ConflictStrategy.manual,
            conflictResolver: (_) => const AcceptServer(),
          ),
        );

        final result = await service.resolve(edit(), conflict);

        expect(result.resolved, isTrue);
        expect(result.resolution, isA<AcceptServer>());
      },
    );
  });
}
