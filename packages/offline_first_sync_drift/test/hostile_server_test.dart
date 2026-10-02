// What a hostile or broken server can do to the client with its answers —
// the security pass of 2026-10-02. The client must survive any answer: it
// may refuse one, it must not loop on it, and it must not write it over a
// row it is not about.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Expression, Insertable, Variable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _kind = 'test_item';

/// A transport whose answers each test writes.
class _Server implements TransportAdapter {
  /// Answers a pull; the default is the empty page.
  FutureOr<PullPage> Function(String? pageToken) page = (_) =>
      const PullPage(items: []);

  /// Answers a pushed op; the default takes it.
  PushResult Function(Op op) answer = (_) => const PushSuccess();

  /// Answers a forced push; the default takes it.
  PushResult Function(Op op) forced = (_) => const PushSuccess();

  /// Answers a fetch of one record; the default has none.
  FetchResult Function(String id) record = (_) => const FetchNotFound();

  /// Runs while a push is on its way, before it is answered.
  Future<void> Function()? whilePushing;

  int pulls = 0;
  final List<DateTime> pushedAt = [];

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pulls++;
    // A pull that never ends is the finding; the test ends it.
    if (pulls > 500) throw StateError('the pull loop is spinning');
    return page(pageToken);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushedAt.add(DateTime.now());
    final during = whilePushing;
    whilePushing = null;
    await during?.call();
    return BatchPushResult(
      results: [
        for (final op in ops) OpPushResult(opId: op.opId, result: answer(op)),
      ],
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async => forced(op);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      record(id);

  @override
  Future<bool> health() async => true;
}

/// A row with a JSON column: what a column with a JSON converter holds,
/// encoded only when drift writes the row — as drift's own converters do.
final class _Document extends TestItem {
  _Document.fromJson(Map<String, dynamic> json)
    : extra = json['extra'],
      super(
        id: json['id'] as String,
        updatedAt: DateTime.parse(json['updated_at'] as String),
        name: json['name'] as String,
      );

  final Object? extra;
}

final class _DocumentRow implements Insertable<TestItem> {
  const _DocumentRow(this.document);

  final TestItem document;

  @override
  Map<String, Expression<Object>> toColumns(bool nullToAbsent) => {
    ...document.toInsertable().toColumns(nullToAbsent),
    if (document case _Document(:final extra))
      'name': Variable<String>('${document.name} ${jsonEncode(extra)}'),
  };
}

void main() {
  late TestDatabase db;
  late _Server server;

  setUp(() {
    db = TestDatabase();
    server = _Server();
  });
  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: _kind,
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  SyncEngine<TestDatabase> engine({SyncConfig? config}) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table()],
      config: config ?? const SyncConfig(pageSize: 10),
    );
    addTearDown(engine.dispose);
    return engine;
  }

  Map<String, Object?> row(String id, String name, {int minute = 0}) => {
    'id': id,
    'updated_at': DateTime.utc(2026, 10, 2, 12, minute).toIso8601String(),
    'name': name,
  };

  Future<void> write(String id, String name) => db
      .syncWriter()
      .forTable(table())
      .insertAndEnqueue(
        TestItem(id: id, name: name, updatedAt: DateTime.utc(2026, 10, 1)),
      );

  Future<Map<String, String>> names() async => {
    for (final item in await db.select(db.testItems).get()) item.id: item.name,
  };

  group('a pull', () {
    test(
      'ends when every page brings the same row under a new token',
      () async {
        // A row and "there is more" — forever. The cursor never moves.
        server.page = (token) => PullPage(
          items: [row('a', 'A')],
          nextPageToken: 'token-${server.pulls}',
        );

        await engine().sync(pushKinds: const {});

        expect(server.pulls, lessThanOrEqualTo(40));
        expect((await names())['a'], 'A');
      },
    );

    test('ends when a page names itself as the next one', () async {
      server.page = (_) =>
          PullPage(items: [row('a', 'A')], nextPageToken: 'same');

      await engine().sync(pushKinds: const {});

      expect(server.pulls, lessThanOrEqualTo(3));
    });
  });

  group('the answer to a push', () {
    test('is not written over another row than the one it is about', () async {
      await db
          .into(db.testItems)
          .insert(
            TestItem(
              id: 'b',
              name: 'B as it was',
              updatedAt: DateTime.utc(2026),
            ).toInsertable(),
          );
      await write('a', 'mine');
      // A 2xx whose record is somebody else's: another id, other fields.
      server.answer = (op) =>
          PushSuccess(serverData: row('b', 'written by the server'));

      await engine().sync(pullKinds: const {});

      final after = await names();
      expect(after['b'], 'B as it was');
      expect(after['a'], 'mine');
    });

    test('a conflict whose record is another row is not settled with it, nor '
        'written', () async {
      await db
          .into(db.testItems)
          .insert(
            TestItem(
              id: 'b',
              name: 'B as it was',
              updatedAt: DateTime.utc(2026),
            ).toInsertable(),
          );
      await write('a', 'mine');
      server.answer = (op) => PushConflict(
        serverData: row('b', 'written by the server', minute: 30),
        serverTimestamp: DateTime.utc(2026, 10, 2, 12, 30),
      );

      await engine(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      ).sync(pullKinds: const {});

      final after = await names();
      expect(after['b'], 'B as it was');
      expect(after['a'], 'mine');
      expect(await db.takeOutbox(), hasLength(1), reason: 'not settled');
    });
  });

  group('the answer to the push of a resolution', () {
    for (final (label, strategy, answer) in [
      (
        'forced (clientWins)',
        ConflictStrategy.clientWins,
        (_Server server, Map<String, Object?> wrong) =>
            server.forced = (_) => PushSuccess(serverData: wrong),
      ),
      (
        'based on the version it was decided against (lastWriteWins)',
        ConflictStrategy.lastWriteWins,
        (_Server server, Map<String, Object?> wrong) {
          var pushes = 0;
          server.answer = (op) => ++pushes == 1
              ? PushConflict(
                  serverData: row('a', 'theirs'),
                  serverTimestamp: DateTime.utc(2026, 10, 2, 12),
                )
              : PushSuccess(serverData: wrong);
        },
      ),
    ]) {
      test('$label is not written over another row', () async {
        await db
            .into(db.testItems)
            .insert(
              TestItem(
                id: 'b',
                name: 'B as it was',
                updatedAt: DateTime.utc(2026),
              ).toInsertable(),
            );
        // Written after the server's version: the local edit wins.
        await db
            .syncWriter()
            .forTable(table())
            .insertAndEnqueue(
              TestItem(
                id: 'a',
                name: 'mine',
                updatedAt: DateTime.utc(2026, 10, 3),
              ),
              localTimestamp: DateTime.utc(2026, 10, 3),
            );
        if (strategy == ConflictStrategy.clientWins) {
          server.answer = (op) => PushConflict(
            serverData: row('a', 'theirs'),
            serverTimestamp: DateTime.utc(2026, 10, 2, 12),
          );
        }
        answer(server, row('b', 'written by the server', minute: 40));

        await engine(config: SyncConfig(conflictStrategy: strategy))
            .sync(pullKinds: const {});

        expect((await names())['b'], 'B as it was');
      });
    }
  });

  test('the record fetched to restore a row whose stuck edit is dropped is '
      'not written over another row', () async {
    await db
        .into(db.testItems)
        .insert(
          TestItem(
            id: 'b',
            name: 'B as it was',
            updatedAt: DateTime.utc(2026),
          ).toInsertable(),
        );
    await write('a', 'mine');
    server.answer = (_) => PushError(TransportException.httpError(422));
    final e = engine();
    for (var i = 0; i < const SyncConfig().maxOutboxTryCount; i++) {
      await e.sync(pullKinds: const {});
    }
    expect(await e.getStuckOperations(), hasLength(1));
    // Asked for "a", the server answers with "b".
    server.record = (_) =>
        FetchSuccess(data: row('b', 'written by the server', minute: 50));

    await e.dropStuckOperations();

    expect((await names())['b'], 'B as it was');
  });

  group('a Retry-After', () {
    test('of a year holds the automatic retry back for a day at most: a '
        'longer timer overflows on the web and fires at once', () async {
      final e = engine(
        config: const SyncConfig(
          pushOnEnqueue: true,
          enqueuePushDebounce: Duration(milliseconds: 10),
          backoffMin: Duration(milliseconds: 40),
          backoffMax: Duration(milliseconds: 100),
        ),
      );
      server.answer = (_) => const PushError(
        TransportException(
          'HTTP error 503',
          statusCode: 503,
          retryAfter: Duration(days: 365),
        ),
      );

      await write('a', 'mine');
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      OutboxEntry? entry;
      while (entry?.nextAttemptAt == null) {
        if (DateTime.now().isAfter(deadline)) fail('no retry was scheduled');
        await Future<void>.delayed(const Duration(milliseconds: 5));
        entry = (await e.getOutboxEntries()).firstOrNull;
      }

      // A day from when it was scheduled, a moment after it was tried.
      expect(
        entry!.nextAttemptAt!.difference(entry.lastTriedAt!),
        lessThanOrEqualTo(const Duration(days: 1, seconds: 1)),
      );
    });
  });

  group('JSON nested deeper than a stack', () {
    // Decoding takes any depth; encoding it again, comparing it, printing
    // it recurses, and runs out of stack at a few thousand levels.
    Object deep(int levels) {
      Object value = 'bottom';
      for (var i = 0; i < levels; i++) {
        value = [value];
      }
      return value;
    }

    test('in a pulled row skips that row; the rows around it arrive, and the '
        'pull is not stuck on it', () async {
      final documents = SyncableTable<TestItem>(
        kind: _kind,
        table: db.testItems,
        fromJson: _Document.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: _DocumentRow.new,
        getId: (item) => item.id,
        getUpdatedAt: (item) => item.updatedAt,
      );
      server.page = (_) => PullPage(
        items: [
          {...row('a', 'A', minute: 1), 'extra': 1},
          {...row('b', 'B', minute: 2), 'extra': deep(100000)},
          {...row('c', 'C', minute: 3), 'extra': 3},
        ],
      );
      final errors = <SyncErrorEvent>[];
      final e = SyncEngine<TestDatabase>(
        db: db,
        transport: server,
        tables: [documents],
      );
      addTearDown(e.dispose);
      final sub = e.events.listen((event) {
        if (event is SyncErrorEvent) errors.add(event);
      });
      addTearDown(sub.cancel);

      await e.sync(pushKinds: const {});

      expect(await names(), {'a': 'A 1', 'c': 'C 3'});
      expect(errors.single.error, isA<ParseException>());
    });

    test('in a conflict\'s record does not fail the push of the kind at '
        'every sync', () async {
      await write('a', 'mine');
      server.answer = (op) => PushConflict(
        serverData: {...row('a', 'theirs', minute: 30), 'extra': deep(100000)},
        serverTimestamp: DateTime.utc(2026, 10, 2, 12, 30),
      );
      final e = engine(
        config: const SyncConfig(conflictStrategy: ConflictStrategy.serverWins),
      );

      for (var i = 0; i < 2; i++) {
        await expectLater(e.sync(pullKinds: const {}), completes);
      }
    });

    test('in the answer to a push does not keep the edits queued behind it '
        'from going out', () async {
      await write('a', 'first');
      server
        ..answer = ((op) => PushSuccess(
          serverData: {...row('a', 'first'), 'extra': deep(100000)},
        ))
        // An edit made while the first one is on its way waits for its
        // answer, and is re-based onto it.
        ..whilePushing = () => db
            .syncWriter()
            .forTable(table())
            .replaceAndEnqueue(
              TestItem(
                id: 'a',
                name: 'second',
                updatedAt: DateTime.utc(2026, 10, 1, 1),
              ),
              baseUpdatedAt: DateTime.utc(2026, 10, 1),
              changedFields: {'name'},
            );
      final e = engine();

      await expectLater(e.sync(pullKinds: const {}), completes);
      await expectLater(e.sync(pullKinds: const {}), completes);
      expect(await db.takeOutbox(), isEmpty);
    });
  });
}
