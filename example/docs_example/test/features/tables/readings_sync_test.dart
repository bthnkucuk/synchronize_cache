import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/data/readings_sync.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// The readings: queued without waking the session's engine, and sent by an
/// engine of their own in batches — `POST /batch`, a few at a time — whose
/// operations the server answers one by one; a `429` with `Retry-After` is
/// waited out as the server asked.
void main() {
  late FakeBackend backend;
  late AppDatabase db;
  late FeatureRepository repository;

  setUp(() {
    backend = FakeBackend();
    db = createTestDatabase();
    repository = FeatureRepository(db, userId: 'alice', deviceId: 'A');
  });

  tearDown(() => db.close());

  Future<ReadingsSync> readings({
    int batchSize = 25,
    int pushConcurrency = 2,
  }) async {
    final authorization = await signIn(backend, 'alice');
    final sync = ReadingsSync(
      db: db,
      backendUrl: backendUrl,
      token: () async => authorization,
      client: backend.client,
      device: 'A',
      batchSize: batchSize,
      pushConcurrency: pushConcurrency,
    );
    addTearDown(sync.dispose);
    return sync;
  }

  Future<List<String>> queued() async => [
    for (final entry in await db.outbox.getEntries(
      kinds: const {FeatureKinds.readings},
    ))
      entry.entityId,
  ];

  test('20 readings go out in one request, and the server has every one, '
      'stamped with this device', () async {
    final sync = await readings();
    final written = await repository.addReadings(20);

    final send = await sync.send();

    expect(send.requests, 1);
    expect(send.batchRequests, 1);
    expect(send.exchanges.single.ids, hasLength(20));
    expect(send.sent, 20);
    expect(send.rejected, isEmpty);
    expect(await queued(), isEmpty);
    for (final reading in written) {
      final stored = backend.records['readings/${reading.id}']!;
      expect(stored['device_id'], 'A');
      expect(stored['value'], reading.value);
    }
    expect(send.summary, contains('1 request carrying 20 operations'));
  });

  test('60 readings in batches of 10, two in flight at a time', () async {
    final sync = await readings(batchSize: 10);
    await repository.addReadings(60);

    final send = await sync.send();

    expect(send.batchRequests, 6);
    expect(send.maxInFlight, 2);
    expect(send.sent, 60);
    expect(await queued(), isEmpty);
  });

  test('the readings the server refuses are refused alone: they stay '
      'queued with their error, the rest are sent', () async {
    final sync = await readings();
    final written = await repository.addReadings(20, outOfRange: {3, 11});
    final refused = {written[3].id, written[11].id};

    final send = await sync.send();

    expect(send.requests, 1);
    expect(send.sent, 18);
    expect(send.rejected.keys.toSet(), refused);
    expect(send.rejected.values, everyElement(contains('400')));
    expect(backend.records['readings/${written[3].id}'], isNull);
    expect(backend.records['readings/${written[4].id}'], isNotNull);
    final left = await db.outbox.getEntries(
      kinds: const {FeatureKinds.readings},
    );
    expect({for (final entry in left) entry.entityId}, refused);
    expect(left.map((entry) => entry.tryCount), everyElement(1));
  });

  test('a 429 with Retry-After is waited out as the server asked, not by '
      "the transport's own backoff", () async {
    final sync = await readings();
    await repository.addReadings(5);
    await backend.client.post(
      backendUrl.replace(path: '/simulate/throttle'),
      headers: {'Authorization': await signIn(backend, 'alice')},
      body: '{"requests": 1, "retryAfter": 1, "kind": "readings"}',
    );
    final told = <ReadingsWire>[];
    sync.wire.addListener(() => told.add(sync.wire.value));

    final send = await sync.send();

    expect([for (final e in send.exchanges) e.status], [429, 200]);
    expect(send.exchanges.first.retryAfter, const Duration(seconds: 1));
    expect(send.waits.single, greaterThanOrEqualTo(const Duration(seconds: 1)));
    expect(send.waits.single, lessThan(const Duration(milliseconds: 1800)));
    expect(send.sent, 5);
    // While it waited, the readings of the batch were said to wait, until
    // when the server said.
    final waiting = told.firstWhere((wire) => wire.waitingUntil != null);
    expect(waiting.waiting, hasLength(5));
  });

  test("the session's push-after-write listener keeps hearing, and a "
      'reading does not call it', () async {
    final kinds = <String>[];
    void hook(String kind) => kinds.add(kind);
    db.addOutboxCommittedListener(hook);
    addTearDown(() => db.removeOutboxCommittedListener(hook));
    final sync = await readings();

    await repository.addReadings(3);
    await sync.send();
    await repository.addLabel('Home');

    expect(kinds, [FeatureKinds.labels]);
  });
}
