// What a pull and a full resync commit. A page used to be two commits — its
// rows in the batch's transaction, the cursor on its own — and a full resync
// wrote its bookkeeping (cursors reset, the "under way" mark, the time it
// finished) one statement at a time. Every commit is a write to storage; on
// the web one to IndexedDB or OPFS.
import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'test_item';

/// Records the writes of every outermost transaction, and the writes made
/// outside any — each a commit of its own.
class _Commits extends QueryInterceptor {
  final List<List<String>> transactions = [];
  final List<String> outside = [];
  final Map<TransactionExecutor, List<String>> _of = {};
  int nestedTransactions = 0;

  /// The transactions that wrote something.
  List<List<String>> get writing => [
    for (final writes in transactions)
      if (writes.isNotEmpty) writes,
  ];

  void reset() {
    transactions.clear();
    outside.clear();
    _of.clear();
    nestedTransactions = 0;
  }

  void _write(QueryExecutor executor, String sql) {
    final writes = executor is TransactionExecutor ? _of[executor] : null;
    (writes ?? outside).add(sql);
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    final transaction = super.beginTransaction(parent);
    final outer = parent is TransactionExecutor ? _of[parent] : null;
    if (outer != null) {
      nestedTransactions++;
      _of[transaction] = outer;
    } else {
      final writes = <String>[];
      transactions.add(writes);
      _of[transaction] = writes;
    }
    return transaction;
  }

  @override
  Future<void> runBatched(QueryExecutor executor, BatchedStatements batch) {
    for (final execution in batch.arguments) {
      _write(executor, batch.statements[execution.statementIndex]);
    }
    return super.runBatched(executor, batch);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _write(executor, statement);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _write(executor, statement);
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _write(executor, statement);
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _write(executor, statement);
    return super.runCustom(executor, statement, args);
  }
}

/// Serves [rows] in pages of the size asked for, by `updatedSince`.
class _PagedTransport extends MockTransport {
  _PagedTransport(this.rows);

  final List<Map<String, Object?>> rows;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pullCallCount++;
    final after = [
      for (final row in rows)
        if (DateTime.parse(row['updated_at']! as String).isAfter(updatedSince))
          row,
    ];
    return PullPage(items: after.take(pageSize).toList());
  }
}

Map<String, Object?> _row(int n) => {
  'id': 'r$n',
  'name': 'row $n',
  'updated_at': DateTime.utc(2026, 5, 1, 0, 0, n).toIso8601String(),
};

void main() {
  late _Commits commits;
  late TestDatabase db;
  late SyncEngine<TestDatabase> engine;
  late _PagedTransport transport;

  setUp(() {
    commits = _Commits();
    db = TestDatabase(NativeDatabase.memory().interceptWith(commits));
    transport = _PagedTransport([for (var n = 1; n <= 5; n++) _row(n)]);
    engine = SyncEngine<TestDatabase>(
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
      config: const SyncConfig(pageSize: 2),
    );
  });

  tearDown(() async {
    engine.dispose();
    await db.close();
  });

  bool rows(String sql) => sql.contains('"test_items"');
  bool cursor(String sql) => sql.contains('sync_cursors');

  test('a pulled page is one commit: its rows and its cursor', () async {
    // A push-only sync: the engine's indexes, and no full resync.
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await db.setCursor(_kind, Cursor(ts: DateTime.utc(2026), lastId: ''));
    await db.setCursor(
      CursorKinds.fullResync,
      Cursor(ts: DateTime.now().toUtc(), lastId: ''),
    );
    commits.reset();

    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});

    expect(stats.pulled, 5);
    expect(commits.outside, isEmpty);
    // Pages of 2, 2 and 1 row.
    expect(commits.writing, hasLength(3));
    for (final page in commits.writing) {
      expect(page.any(rows), isTrue, reason: '$page');
      expect(page.any(cursor), isTrue, reason: '$page');
    }
    expect((await db.getCursor(_kind))!.lastId, 'r5');
  });

  test('a page the database refuses a row of is still one commit, and the '
      'row is reported once it is', () async {
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    await db.setCursor(
      CursorKinds.fullResync,
      Cursor(ts: DateTime.now().toUtc(), lastId: ''),
    );
    // A trigger that refuses one row, as a constraint would.
    await db.customStatement(
      'CREATE TRIGGER refuse_r2 BEFORE INSERT ON test_items '
      "WHEN NEW.id = 'r2' BEGIN SELECT RAISE(ABORT, 'refused'); END",
    );
    final reported = <SyncErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is SyncErrorEvent) reported.add(event);
    });
    addTearDown(subscription.cancel);
    commits.reset();

    final stats = await engine.sync(pushKinds: const {}, pullKinds: {_kind});
    await Future<void>.delayed(Duration.zero);

    expect(stats.pulled, 5);
    expect(commits.outside, isEmpty);
    expect(commits.writing, hasLength(3));
    expect(
      [for (final item in await db.select(db.testItems).get()) item.id],
      ['r1', 'r3', 'r4', 'r5'],
    );
    expect(reported, hasLength(1));
    expect('${reported.single.error}', contains('r2'));
    expect((await db.getCursor(_kind))!.lastId, 'r5');
  });

  test('a full resync commits its bookkeeping in a transaction at each end, '
      'and writes nothing outside one', () async {
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    commits.reset();

    await engine.fullResync();

    expect(commits.outside, isEmpty);
    final writing = commits.writing;
    // Reset and marked, three pages, finished and unmarked.
    expect(writing, hasLength(5));
    expect(writing.first.every(cursor), isTrue, reason: '${writing.first}');
    expect(writing.last.every(cursor), isTrue, reason: '${writing.last}');
    for (final page in writing.sublist(1, 4)) {
      expect(page.any(rows) && page.any(cursor), isTrue, reason: '$page');
    }
    expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNull);
    expect(await db.getCursor(CursorKinds.fullResync), isNotNull);
  });

  test('a full resync that fails half way leaves its mark, and the next one '
      'continues', () async {
    await engine.sync(pushKinds: {_kind}, pullKinds: const {});
    var calls = 0;
    final failing = _FailingSecondPage(transport.rows, () => ++calls);
    final interrupted = SyncEngine<TestDatabase>(
      db: db,
      transport: failing,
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
      config: const SyncConfig(pageSize: 2),
    );
    addTearDown(interrupted.dispose);

    await expectLater(interrupted.fullResync(), throwsA(isA<SyncException>()));

    expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNotNull);
    expect((await db.getCursor(_kind))!.lastId, 'r2');

    await engine.fullResync();
    expect(await db.getCursor(CursorKinds.fullResyncInProgress), isNull);
    expect((await db.select(db.testItems).get()).length, 5);
  });

  test(
    'SyncWriter.insertAndEnqueue opens 1 transaction with 0 nested SAVEPOINTs',
    () async {
      final writer = db.syncWriter().forTable(
        SyncableTable<TestItem>(
          kind: _kind,
          table: db.testItems,
          fromJson: TestItem.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
          getId: (item) => item.id,
          getUpdatedAt: (item) => item.updatedAt,
        ),
      );
      await db.getSyncOwner();
      commits.reset();

      await writer.insertAndEnqueue(
        TestItem(
          id: 'item-1',
          updatedAt: DateTime.utc(2026, 1, 1),
          name: 'Alpha',
        ),
      );

      expect(commits.nestedTransactions, 0);
      expect(commits.transactions, hasLength(1));
    },
  );

  test('SyncWriter.enqueueDelete opens 0 standalone transactions for a single DeleteOp', () async {
    final writer = db.syncWriter().forTable(
      SyncableTable<TestItem>(
        kind: _kind,
        table: db.testItems,
        fromJson: TestItem.fromJson,
        toJson: (item) => item.toJson(),
        toInsertable: (item) => item.toInsertable(),
        getId: (item) => item.id,
        getUpdatedAt: (item) => item.updatedAt,
      ),
    );
    await db.getSyncOwner();
    commits.reset();

    await writer.enqueueDelete(
      id: 'item-1',
      localTimestamp: DateTime.utc(2026, 1, 1),
    );

    expect(commits.transactions, isEmpty);
    expect(commits.nestedTransactions, 0);
  });

  test('PushService records failed and postponed ops inside its batch transaction with 0 nested SAVEPOINTs', () async {
    final failingEngine = SyncEngine<TestDatabase>(
      db: db,
      transport: _FailingPushTransport(),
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
    );
    addTearDown(failingEngine.dispose);

    await db.enqueue(
      UpsertOp(
        opId: 'op-fail',
        kind: _kind,
        id: 'item-1',
        localTimestamp: DateTime.utc(2026, 1, 1),
        payloadJson: const {'id': 'item-1', 'name': 'Alpha'},
      ),
    );
    await db.enqueue(
      UpsertOp(
        opId: 'op-reject',
        kind: _kind,
        id: 'item-2',
        localTimestamp: DateTime.utc(2026, 1, 2),
        payloadJson: const {'id': 'item-2', 'name': 'Beta'},
      ),
    );
    await db.ensureSyncIndexes();
    commits.reset();

    await failingEngine.sync(pullKinds: const {});

    expect(commits.nestedTransactions, 0);
  });
}

final class _FailingPushTransport extends MockTransport {
  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(
          opId: op.opId,
          result: PushError(
            op.opId == 'op-fail'
                ? const NetworkException('offline')
                : TransportException.httpError(422),
          ),
        ),
    ],
  );
}

/// Serves the first page and fails the second.
class _FailingSecondPage extends _PagedTransport {
  _FailingSecondPage(super.rows, this._call);

  final int Function() _call;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) {
    if (_call() == 2) throw const NetworkException('the connection dropped');
    return super.pull(
      kind: kind,
      updatedSince: updatedSince,
      pageSize: pageSize,
      pageToken: pageToken,
      afterId: afterId,
      includeDeleted: includeDeleted,
    );
  }
}
