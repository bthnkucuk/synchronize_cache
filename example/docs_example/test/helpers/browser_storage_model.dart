import 'dart:io';

import 'package:docs_example/database/database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// A database in memory that keeps what a browser's IndexedDB would keep —
/// drift 2.35's `WasmStorageImplementation.sharedIndexedDb` (and
/// `unsafeIndexedDb`), which QA's browsers used: SQLite runs on a copy in
/// memory, and the copy is written to IndexedDB when drift flushes it.
///
/// drift flushes after a statement that runs *outside* a transaction — an
/// insert, an update, a delete, a custom statement, a batch — and not after
/// the `COMMIT` of a transaction: it runs while the transaction is still
/// open by drift's count (`_WasmDelegate._runWithArgs` skips the flush
/// `if (isInTransaction)`, and the engine clears that flag only after the
/// commit returns). What a transaction wrote waits in memory for the next
/// statement outside one; a reload of the only tab ends the worker that
/// holds it, and it is gone.
///
/// [persisted] is what IndexedDB holds: a snapshot taken at every flush
/// ([reload] opens it, as the page after a reload does).
final class BrowserStorageModel extends QueryInterceptor {
  new(this._file);

  final File _file;

  /// How many times the storage was flushed.
  int flushes = 0;

  /// Opens a database in memory with this storage under it.
  static ({AppDatabase db, BrowserStorageModel storage}) open(Directory dir) {
    final storage = BrowserStorageModel(File('${dir.path}/indexeddb.sqlite'));
    final db = AppDatabase(NativeDatabase.memory().interceptWith(storage));
    return (db: db, storage: storage);
  }

  /// The database a reload finds: what the last flush persisted.
  AppDatabase reload() => AppDatabase(NativeDatabase(_file));

  Future<void> _flush(QueryExecutor executor) async {
    if (executor is TransactionExecutor) return;
    if (_file.existsSync()) _file.deleteSync();
    await executor.runCustom("VACUUM INTO '${_file.path}'");
    flushes++;
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    await executor.runCustom(statement, args);
    await _flush(executor);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final id = await executor.runInsert(statement, args);
    await _flush(executor);
    return id;
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await executor.runUpdate(statement, args);
    await _flush(executor);
    return rows;
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await executor.runDelete(statement, args);
    await _flush(executor);
    return rows;
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) async {
    await executor.runBatched(statements);
    await _flush(executor);
  }
}
