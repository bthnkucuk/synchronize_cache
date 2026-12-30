// With pushOnEnqueue on, a send that failed for a reason that is not the
// operation's — no connection, a server that is down — is tried again by
// the engine itself, backing off, instead of waiting for the next write or
// a sync the app starts.
import 'dart:async';

import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'test_item';

class _Transport implements TransportAdapter {
  /// What each push answers, in turn; after the last, success.
  final List<Object> failures = [];

  final List<DateTime> pushedAt = [];

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushedAt.add(DateTime.now());
    final failure = failures.isEmpty ? null : failures.removeAt(0);
    return BatchPushResult(
      results: [
        for (final op in ops)
          OpPushResult(
            opId: op.opId,
            result: failure == null ? const PushSuccess() : PushError(failure),
          ),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async => const PullPage(items: []);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

const _offline = NetworkException('connection reset');

void main() {
  late TestDatabase db;
  late _Transport transport;

  setUp(() {
    db = TestDatabase();
    transport = _Transport();
  });
  tearDown(() => db.close());

  SyncEngine<TestDatabase> engine({
    bool pushOnEnqueue = true,
    Duration backoffMin = const Duration(milliseconds: 40),
    Duration backoffMax = const Duration(milliseconds: 100),
  }) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      ],
      config: SyncConfig(
        pushOnEnqueue: pushOnEnqueue,
        enqueuePushDebounce: const Duration(milliseconds: 10),
        backoffMin: backoffMin,
        backoffMax: backoffMax,
      ),
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Future<void> write(String id) => db
      .syncWriter()
      .forTable(
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      )
      .insertAndEnqueue(
        TestItem(id: id, name: id, updatedAt: DateTime.utc(2026, 5, 1)),
      );

  /// Waits until [done] holds, for at most [limit].
  Future<void> until(
    FutureOr<bool> Function() done, {
    Duration limit = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(limit);
    while (!await done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a send that failed without a connection is tried again without a '
      'write', () async {
    final e = engine();
    transport.failures.add(_offline);

    await write('a');
    await until(() async => (await db.takeOutbox()).isEmpty);

    expect(transport.pushedAt, hasLength(2));
    expect(await e.getOutboxEntries(), isEmpty);
  });

  test('the retries back off up to backoffMax', () async {
    engine();
    transport.failures.addAll([_offline, _offline, _offline, _offline]);

    await write('a');
    await until(() async => (await db.takeOutbox()).isEmpty);

    final gaps = [
      for (var i = 1; i < transport.pushedAt.length; i++)
        transport.pushedAt[i].difference(transport.pushedAt[i - 1]),
    ];
    expect(gaps, hasLength(4));
    // 40, 80, then capped at 100 — timers never fire early.
    const expected = [40, 80, 100, 100];
    for (var i = 0; i < gaps.length; i++) {
      expect(
        gaps[i].inMilliseconds,
        greaterThanOrEqualTo(expected[i] - 2),
        reason: 'gap $i: $gaps',
      );
    }
    expect(gaps.last.inMilliseconds, lessThan(1000), reason: 'capped');
  });

  test('the entry says when it is tried again', () async {
    final e = engine(
      backoffMin: const Duration(seconds: 30),
      backoffMax: const Duration(minutes: 1),
    );
    transport.failures.add(_offline);

    await write('a');
    await until(() async => transport.pushedAt.isNotEmpty);
    await until(
      () async => (await e.getOutboxEntries()).single.nextAttemptAt != null,
    );

    final entry = (await e.getOutboxEntries()).single;
    expect(entry.lastError, contains('connection reset'));
    expect(
      entry.nextAttemptAt!.difference(entry.lastTriedAt!),
      greaterThanOrEqualTo(const Duration(seconds: 29)),
    );
  });

  test('a retry run says what started it', () async {
    final e = engine();
    final triggers = <SyncTrigger>[];
    final sub = e.events.listen((event) {
      if (event is SyncRunStarted) triggers.add(event.trigger);
    });
    addTearDown(sub.cancel);
    transport.failures.add(_offline);

    await write('a');
    await until(() async => (await db.takeOutbox()).isEmpty);

    expect(triggers, [SyncTrigger.enqueue, SyncTrigger.retry]);
  });

  test('an operation the server turned down is not retried by '
      'itself', () async {
    engine();
    transport.failures.add(TransportException.httpError(422));

    await write('a');
    await until(() async => transport.pushedAt.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(transport.pushedAt, hasLength(1));
    expect(await db.takeOutbox(), hasLength(1));
  });

  test('without pushOnEnqueue a failed sync waits for the next one', () async {
    final e = engine(pushOnEnqueue: false);
    transport.failures.add(_offline);

    await write('a');
    await e.sync(pullKinds: const {});
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(transport.pushedAt, hasLength(1));
    expect((await e.getOutboxEntries()).single.nextAttemptAt, isNull);
  });

  test('turning pushOnEnqueue off drops the retry it scheduled', () async {
    final e = engine();
    transport.failures.add(_offline);

    await write('a');
    await until(
      () async =>
          (await e.getOutboxEntries()).firstOrNull?.nextAttemptAt != null,
    );
    e.setPushOnEnqueue(false);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(transport.pushedAt, hasLength(1));
    expect((await e.getOutboxEntries()).single.nextAttemptAt, isNull);
  });

  test('a watched entry sees the retry being scheduled', () async {
    final e = engine(
      backoffMin: const Duration(seconds: 30),
      backoffMax: const Duration(minutes: 1),
    );
    transport.failures.add(_offline);
    final times = <DateTime?>[];
    final sub = e
        .watchOutboxEntry(_kind, 'a')
        .listen((entries) => times.add(entries.firstOrNull?.nextAttemptAt));
    addTearDown(sub.cancel);

    await write('a');
    await until(() => times.any((t) => t != null));
  });

  // RT-2: a server that says when to come back (`Retry-After` on a 429 or a
  // 503) is not asked again before that — its time counts, not the engine's
  // own backoff, which would come back sooner.
  group('a Retry-After the server sent', () {
    TransportException refused(Duration after) => TransportException(
      'HTTP error 503',
      statusCode: 503,
      retryAfter: after,
    );

    test(
      'holds the next attempt back when it is longer than the backoff',
      () async {
        final e = engine();
        transport.failures.add(refused(const Duration(milliseconds: 400)));

        await write('a');
        await until(
          () async => (await e.getOutboxEntries()).any(
            (entry) => entry.nextAttemptAt != null,
          ),
        );
        final entry = (await e.getOutboxEntries()).single;
        await until(() async => (await db.takeOutbox()).isEmpty);

        expect(transport.pushedAt, hasLength(2));
        final waited = transport.pushedAt[1].difference(transport.pushedAt[0]);
        expect(
          waited,
          greaterThanOrEqualTo(const Duration(milliseconds: 400)),
          reason: 'the own backoff is 40 ms',
        );
        expect(entry.tryCount, 0, reason: 'not the operation\'s fault');
        expect(entry.lastError, contains('503'));
      },
    );

    test('is known to the app as the failure\'s retryAfter', () {
      final info = SyncErrorInfo.fromError(refused(const Duration(seconds: 2)));
      expect(info.retryAfter, const Duration(seconds: 2));
      expect(info.isEnvironmental, isTrue);
    });

    test('a shorter one leaves the backoff as it is', () async {
      engine(backoffMin: const Duration(milliseconds: 60));
      transport.failures.add(refused(const Duration(milliseconds: 1)));

      await write('a');
      await until(() async => (await db.takeOutbox()).isEmpty);

      final waited = transport.pushedAt[1].difference(transport.pushedAt[0]);
      expect(waited, greaterThanOrEqualTo(const Duration(milliseconds: 60)));
    });
  });

  test('a conflict resolution push failing with an environmental error '
      'schedules an automatic retry under pushOnEnqueue', () async {
    final server = VersionedServer();
    final table = SyncableTable<Card>(
      kind: 'card',
      table: db.cards,
      fromJson: Card.fromJson,
      toJson: (c) => c.toJson(),
      toInsertable: (c) => c.toInsertable(),
      getId: (c) => c.id,
      getUpdatedAt: (c) => c.updatedAt,
    );
    final conflictEngine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table],
      config: const SyncConfig(
        conflictStrategy: ConflictStrategy.autoPreserve,
        pushOnEnqueue: true,
        enqueuePushDebounce: Duration(milliseconds: 10),
        backoffMin: Duration(seconds: 30),
        backoffMax: Duration(minutes: 1),
      ),
    );
    addTearDown(conflictEngine.dispose);

    server.writeAsAnotherDevice('c1', {
      'title': 'Initial',
      'body': 'Initial body',
    });
    await conflictEngine.sync();
    final v1 = server.versionOf('c1');

    server
      ..writeAsAnotherDevice('c1', {'body': 'Server body'})
      ..answer = (op) => op.opId.contains(':resolve:')
          ? const PushError(NetworkException('connection dropped'))
          : null;

    await SyncWriter<TestDatabase>(db)
        .forTable(table)
        .replaceAndEnqueue(
          Card(
            id: 'c1',
            updatedAt: DateTime.utc(2026, 5, 1, 14),
            title: 'Local title',
            body: 'Initial body',
          ),
          baseUpdatedAt: v1,
          changedFields: const {'title'},
        );

    await until(
      () async =>
          (await conflictEngine.getOutboxEntries(ids: const {'c1'}))
              .single
              .nextAttemptAt !=
          null,
    );

    final entry = (await conflictEngine.getOutboxEntries(ids: const {'c1'}))
        .single;
    expect(entry.nextAttemptAt, isNotNull);
  });
}
