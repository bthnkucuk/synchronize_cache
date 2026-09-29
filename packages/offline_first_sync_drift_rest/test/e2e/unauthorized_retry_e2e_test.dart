// A token that expired mid-session (K2-16): the request that was answered
// 401 is sent once more with renewed credentials, instead of failing —
// every op of the batch with it — until the next sync.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

import 'helpers/test_database.dart';
import 'helpers/test_server.dart';

void main() {
  late TestServer server;

  setUp(() async {
    server = TestServer()..requiredAuthorization = 'Bearer fresh';
    await server.start();
  });

  tearDown(() => server.stop());

  /// A transport that starts with an expired token and renews it to
  /// [renewTo], counting renewals.
  (RestTransport, List<String>) transportWith({
    String renewTo = 'Bearer fresh',
    bool withRefresh = true,
    int pushConcurrency = 1,
    bool enableBatch = false,
  }) {
    final renewals = <String>[];
    var current = 'Bearer expired';
    final transport = RestTransport(
      base: server.baseUrl,
      token: () async => current,
      refreshToken: withRefresh
          ? () async {
              renewals.add(renewTo);
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return current = renewTo;
            }
          : null,
      backoffMin: const Duration(milliseconds: 1),
      backoffMax: const Duration(milliseconds: 2),
      maxRetries: 1,
      pushConcurrency: pushConcurrency,
      enableBatch: enableBatch,
    );
    addTearDown(transport.close);
    return (transport, renewals);
  }

  UpsertOp upsert(int n) => UpsertOp(
    opId: 'op-$n',
    kind: 'test_entity',
    id: 'id-$n',
    localTimestamp: DateTime.utc(2026),
    payloadJson: {'id': 'id-$n', 'name': 'n$n'},
  );

  test('a push answered 401 is sent again with the renewed token', () async {
    final (transport, renewals) = transportWith();

    final result = await transport.push([upsert(1), upsert(2), upsert(3)]);

    expect(
      result.results.map((r) => r.result),
      everyElement(isA<PushSuccess>()),
    );
    expect(renewals, hasLength(1), reason: 'one renewal for the whole push');
    expect(server.unauthorizedCount, 1, reason: 'the others use it at once');
    expect(server.getAll('test_entity'), hasLength(3));
  });

  test('requests rejected together share one renewal', () async {
    final (transport, renewals) = transportWith(pushConcurrency: 3);

    final result = await transport.push([upsert(1), upsert(2), upsert(3)]);

    expect(
      result.results.map((r) => r.result),
      everyElement(isA<PushSuccess>()),
    );
    expect(renewals, hasLength(1));
  });

  test('a second 401 fails the request as before', () async {
    final (transport, renewals) = transportWith(renewTo: 'Bearer also-bad');

    final result = await transport.push([upsert(1), upsert(2)]);

    expect(renewals, hasLength(1));
    for (final item in result.results) {
      final error = (item.result as PushError).error;
      expect(
        error,
        isA<TransportException>().having((e) => e.statusCode, 'status', 401),
      );
      expect(SyncErrorInfo.fromError(error).isEnvironmental, isTrue);
    }
    expect(server.getAll('test_entity'), isEmpty);
  });

  test('a pull answered 401 is sent again with the renewed token', () async {
    server.seed('test_entity', {'id': 'a', 'name': 'a'});
    final (transport, renewals) = transportWith();

    final page = await transport.pull(
      kind: 'test_entity',
      updatedSince: DateTime.utc(2000),
      pageSize: 10,
    );

    expect(page.items.map((row) => row['id']), ['a']);
    expect(renewals, hasLength(1));
  });

  test('a fetch and a force push are renewed too', () async {
    server.seed('test_entity', {'id': 'a', 'name': 'a'});
    final (transport, renewals) = transportWith();

    final fetched = await transport.fetch(kind: 'test_entity', id: 'a');
    final forced = await transport.forcePush(upsert(1));

    expect(fetched, isA<FetchSuccess>());
    expect(forced, isA<PushSuccess>());
    expect(renewals, hasLength(1));
  });

  test('a batch answered 401 is sent again with the renewed token', () async {
    final (transport, renewals) = transportWith(enableBatch: true);

    final result = await transport.push([upsert(1), upsert(2)]);

    expect(
      result.results.map((r) => r.result),
      everyElement(isA<PushSuccess>()),
    );
    expect(renewals, hasLength(1));
  });

  test('without refreshToken the token is asked again, and a request that '
      'would carry the same one is not sent twice', () async {
    final (transport, renewals) = transportWith(withRefresh: false);

    final result = await transport.push([upsert(1)]);

    expect(renewals, isEmpty);
    expect(server.unauthorizedCount, 1);
    expect(
      (result.results.single.result as PushError).error,
      isA<TransportException>(),
    );
  });

  // RT-3: a token that expires between two pages of a pull. The page that
  // was answered 401 is asked for again with the renewed token — from where
  // the pull was, not from its first page — and the kind's sync goes on.
  test(
    'a 401 on page 2 of a pull: renewed, and the pull goes on from page 2',
    () async {
      server.requiredAuthorization = 'Bearer before';
      for (var i = 0; i < 25; i++) {
        server.seed('test_entity', {
          'id': 'row-${i.toString().padLeft(2, '0')}',
          'name': 'row $i',
        });
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final renewals = <String>[];
      var current = 'Bearer before';
      final transport = RestTransport(
        base: server.baseUrl,
        token: () async => current,
        refreshToken: () async {
          renewals.add('renewed');
          return current = 'Bearer after';
        },
        backoffMin: const Duration(milliseconds: 1),
        backoffMax: const Duration(milliseconds: 2),
        maxRetries: 1,
      );
      addTearDown(transport.close);
      final db = TestDatabase();
      addTearDown(db.close);
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestEntity>(
            kind: 'test_entity',
            table: db.testEntities,
            fromJson: TestEntity.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        config: const SyncConfig(pageSize: 10),
      );
      addTearDown(engine.dispose);
      // Page 1 goes through with the old token; from then on it is refused.
      server
        ..recordedRequests.clear()
        ..expireAuthorizationAfter(1, to: 'Bearer after');

      final stats = await engine.sync();

      final lists = [
        for (final request in server.recordedRequests)
          if (request.method == 'GET' && request.path == '/test_entity')
            request,
      ];
      expect(renewals, hasLength(1));
      expect(server.unauthorizedCount, 1);
      expect(lists, hasLength(4), reason: 'pages 1, 2 (401), 2, 3');
      expect(lists[1].headers.value('Authorization'), 'Bearer before');
      expect(lists[2].headers.value('Authorization'), 'Bearer after');
      expect(lists[1].query, isNot(lists[0].query));
      expect(lists[2].query, lists[1].query, reason: 'page 2 again, not 1');
      expect(stats.pulled, 25);
      final rows = await db.select(db.testEntities).get();
      expect(rows.map((row) => row.id).toSet(), hasLength(25));
    },
  );
}
