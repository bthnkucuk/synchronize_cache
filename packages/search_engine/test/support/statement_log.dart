import 'package:drift/drift.dart';

/// Remembers what reaches SQLite: the SELECTs, and how many transactions
/// were opened. For the tests that count statements instead of timing them.
final class StatementLog extends QueryInterceptor {
  final List<String> selects = [];
  int transactions = 0;

  void reset() {
    selects.clear();
    transactions = 0;
  }

  /// How many SELECTs [test] says yes to.
  int count(bool Function(String sql) test) => selects.where(test).length;

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return super.runSelect(executor, statement, args);
  }
}
