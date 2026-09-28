import 'package:drift/drift.dart';

/// One statement a [StatementProbe] saw: its SQL, its arguments, and whether
/// it writes. A batch is seen once per execution — per argument set.
typedef ProbedStatement = ({String sql, List<Object?> args, bool write});

/// One outermost transaction a [StatementProbe] saw begin: the writes made
/// in it — its savepoints' included — and how it ended.
final class ProbedTransaction {
  /// The writes made in it, in order.
  final List<String> writes = [];

  /// Whether it was rolled back: then it committed nothing.
  bool rolledBack = false;

  /// Whether it wrote anything that stayed: a transaction that only read, or
  /// was rolled back, commits nothing.
  bool get wrote => writes.isNotEmpty && !rolledBack;
}

/// Sees every statement sent to the database it is attached to, and counts
/// the commits: the transactions that wrote something, and the writes made
/// outside any — each an implicit transaction of its own. A transaction that
/// only reads commits nothing, and is counted apart.
///
/// Attach it with `AppDatabase(connection.interceptWith(probe))`; a scenario
/// gets such a database from `ScenarioContext.openDatabase`.
final class StatementProbe extends QueryInterceptor {
  /// Every statement, in the order it ran.
  final List<ProbedStatement> statements = [];

  /// Every outermost transaction, in the order it began.
  final List<ProbedTransaction> _transactions = [];

  /// The record of every transaction seen — a savepoint's is its outermost
  /// transaction's: a statement runs on the innermost, the commit is the
  /// outermost's.
  final Map<TransactionExecutor, ProbedTransaction> _records = {};

  /// The outermost transactions only: their rollback is the one that counts.
  final Set<TransactionExecutor> _outermost = {};

  /// The writes made outside any transaction, in order.
  final List<String> writesOutside = [];

  /// Statements that ran as part of a batch (`db.batch`), per execution.
  int batchedStatements = 0;

  /// Transactions that wrote something: the commits.
  int get transactions => _transactions.where((t) => t.wrote).length;

  /// Transactions that only read (or were rolled back).
  int get readOnlyTransactions => _transactions.where((t) => !t.wrote).length;

  /// Writes made outside any transaction, each a commit of its own.
  int get writesOutsideTransaction => writesOutside.length;

  /// Every commit: [transactions] and [writesOutsideTransaction].
  int get commits => transactions + writesOutsideTransaction;

  /// The writes of each transaction that wrote, in the order they began.
  List<List<String>> get writeTransactions => [
    for (final transaction in _transactions)
      if (transaction.wrote) List.unmodifiable(transaction.writes),
  ];

  /// How many statements ran whose SQL [matches].
  int count(bool Function(String sql) matches) =>
      statements.where((s) => matches(s.sql)).length;

  /// The [limit] statements that ran most often, each cut to its first
  /// [width] characters: `25× INSERT INTO "todos" …`.
  List<String> topStatements({int limit = 3, int width = 48}) {
    final counts = <String, int>{};
    for (final statement in statements) {
      final sql = statement.sql.replaceAll(RegExp(r'\s+'), ' ').trim();
      final key = sql.length <= width ? sql : '${sql.substring(0, width)}…';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final entry in sorted.take(limit)) '${entry.value}× ${entry.key}',
    ];
  }

  /// Forgets everything seen so far: what comes next is measured on its own.
  void reset() {
    statements.clear();
    _transactions.clear();
    _records.clear();
    _outermost.clear();
    writesOutside.clear();
    batchedStatements = 0;
  }

  void _see(QueryExecutor executor, String sql, List<Object?> args) {
    final write = _writes(sql);
    statements.add((sql: sql, args: args, write: write));
    if (!write) return;
    if (executor is TransactionExecutor) {
      _recordOf(executor).writes.add(sql);
    } else {
      writesOutside.add(sql);
    }
  }

  /// The record of [executor] — one begun before the last [reset] gets one
  /// now.
  ProbedTransaction _recordOf(TransactionExecutor executor) =>
      _records[executor] ??= _begin(executor);

  ProbedTransaction _begin(TransactionExecutor executor) {
    final record = ProbedTransaction();
    _transactions.add(record);
    _outermost.add(executor);
    return record;
  }

  /// Whether [sql] changes the database: anything but a query, a `PRAGMA`
  /// or an `EXPLAIN`.
  static bool _writes(String sql) {
    final head = sql.trimLeft().toUpperCase();
    return !(head.startsWith('SELECT') ||
        head.startsWith('WITH') ||
        head.startsWith('PRAGMA') ||
        head.startsWith('EXPLAIN') ||
        head.startsWith('VALUES'));
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    final transaction = super.beginTransaction(parent);
    // A nested transaction is a savepoint of the outer one, not a commit of
    // its own.
    _records[transaction] = parent is TransactionExecutor
        ? _recordOf(parent)
        : _begin(transaction);
    return transaction;
  }

  @override
  Future<void> rollbackTransaction(TransactionExecutor inner) {
    if (_outermost.contains(inner)) _records[inner]?.rolledBack = true;
    return super.rollbackTransaction(inner);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    for (final execution in statements.arguments) {
      batchedStatements++;
      _see(
        executor,
        statements.statements[execution.statementIndex],
        execution.arguments,
      );
    }
    return super.runBatched(executor, statements);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _see(executor, statement, args);
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _see(executor, statement, args);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _see(executor, statement, args);
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _see(executor, statement, args);
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _see(executor, statement, args);
    return super.runCustom(executor, statement, args);
  }
}

/// The steps of SQLite's plan for [statement] with [args] — the `detail`
/// column of `EXPLAIN QUERY PLAN`: `SEARCH sync_outbox USING INDEX …`,
/// `SCAN … VIRTUAL TABLE INDEX 0:M…`.
Future<List<String>> queryPlanOf(
  GeneratedDatabase db,
  String statement,
  List<Object?> args,
) async {
  final rows = await db
      .customSelect(
        'EXPLAIN QUERY PLAN $statement',
        variables: [for (final arg in args) Variable<Object>(arg)],
      )
      .get();
  return [for (final row in rows) row.read<String>('detail')];
}
