import 'package:drift/drift.dart';

/// Makes what a transaction wrote survive a reload of the page, in a
/// browser whose database lives in IndexedDB.
///
/// There — drift's `WasmStorageImplementation.sharedIndexedDb` and
/// `unsafeIndexedDb`, which a browser without shared array buffers gets —
/// SQLite runs on a copy of the file in memory, and drift writes the copy
/// to IndexedDB after every statement that runs outside a transaction. Not
/// after a `COMMIT`: drift 2.35 runs it while the transaction still counts
/// as open (`_WasmDelegate._runWithArgs` skips its flush `if
/// (isInTransaction)`, and the flag is cleared only once the commit
/// returned). So what a transaction wrote waited in memory for the next
/// statement outside one, and when the page was reloaded first — the only
/// tab, whose shared worker held the copy — it was gone: QA round 3's N3,
/// the sync log's last run of a page lost on every reload (the store wrote
/// each run in a transaction), and with it any edit of a table nothing
/// else wrote to afterwards.
///
/// This runs one statement outside any transaction after the outermost
/// transaction commits — `SELECT 1`, which writes nothing and makes drift
/// flush what is waiting. A nested transaction (a savepoint) commits into
/// its parent, which does it once it commits itself.
final class DurableCommits extends QueryInterceptor {
  new();

  /// The executor each outermost transaction was begun on.
  static final _begunOn = Expando<QueryExecutor>('DurableCommits');

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    final transaction = parent.beginTransaction();
    if (parent is! TransactionExecutor) _begunOn[transaction] = parent;
    return transaction;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    await inner.send();
    final root = _begunOn[inner];
    if (root == null) return;
    _begunOn[inner] = null;
    try {
      await root.runCustom('SELECT 1');
    } on Object {
      // The database is closing — it flushes itself as it closes.
    }
  }
}
