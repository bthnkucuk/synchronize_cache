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
///
/// And once right after the database opened. The schema's `CREATE`s are
/// flushed one by one, but drift sets the schema version after the
/// migration straight on the database (`database.userVersion`), past the
/// statements that flush: until something was written, IndexedDB held
/// every table and no version. A device first opened as a window only
/// reads its database (who signed in last); reloaded before anybody signed
/// in there, it ran the migration again over its own tables, and failed —
/// on every start after (QA round 5's N36; the schema is now idempotent
/// too, so such a database completes itself and opens again).
final class DurableCommits extends QueryInterceptor {
  new();

  /// The executor each outermost transaction was begun on.
  static final _begunOn = Expando<QueryExecutor>('DurableCommits');

  /// Whether the flush after the open was made.
  var _openedDurably = false;

  @override
  Future<bool> ensureOpen(
    QueryExecutor executor,
    QueryExecutorUser user,
  ) async {
    final opened = await executor.ensureOpen(user);
    // The database opens once, on its first statement; a transaction is
    // opened inside it, after it.
    if (!_openedDurably && executor is! TransactionExecutor) {
      _openedDurably = true;
      try {
        await executor.runCustom('SELECT 1');
      } on Object {
        // The database is closing — it flushes itself as it closes.
      }
    }
    return opened;
  }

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
