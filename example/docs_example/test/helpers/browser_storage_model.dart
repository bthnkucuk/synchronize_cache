import 'dart:io';
import 'dart:typed_data';

import 'package:docs_example/database/database.dart';
import 'package:drift/backends.dart';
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

/// drift's IndexedDB storage one level further down than
/// [BrowserStorageModel]: under the migration, where drift's own
/// `_WasmDelegate` sits (drift 2.35, `package:drift/wasm.dart`).
///
/// [BrowserStorageModel] is an interceptor, and the statements of a
/// migration never pass one: drift runs them on the database's delegate
/// directly (`_BeforeOpeningExecutor`). In a browser they are flushed one by
/// one — `createAll()`'s `CREATE`s run outside any transaction — but the
/// schema version is not: drift sets it after the migration straight on the
/// sqlite3 database (`_SqliteVersionDelegate` → `database.userVersion`),
/// past the statements that flush. It waits in memory for the next write
/// (`writeAutomatically: false`: nothing is written to IndexedDB but by a
/// flush), and a page that only reads the database before it goes keeps
/// every table and no version — QA round 5's N36.
///
/// This models it: [open] gives a connection whose delegate runs SQLite on a
/// working copy and flushes as `_WasmDelegate` does — after a custom
/// statement, an insert, an update or a batch outside a transaction, and on
/// close; not after `COMMIT` (drift still counts the transaction as open),
/// and not after the version. A flush makes [persisted] a copy of what the
/// working copy holds, as IndexedDB holds the file after one. [reload] is
/// the page going away without drift closing anything (the worker ends):
/// what was not flushed is lost, and the next [open] starts from
/// [persisted].
final class IndexedDbModel {
  new(Directory dir, {String name = 'indexeddb'})
    : persisted = File('${dir.path}/$name.sqlite'),
      _dir = dir,
      _name = name;

  final Directory _dir;
  final String _name;

  /// What IndexedDB holds: the file as the last flush left it.
  final File persisted;

  /// How many times a connection flushed.
  int flushes = 0;

  var _copies = 0;
  _IndexedDbDelegate? _current;

  /// A page's connection to the database: SQLite on a copy of what
  /// IndexedDB holds, flushed as drift flushes it.
  QueryExecutor open() {
    final copy = File('${_dir.path}/$_name.copy${_copies++}.sqlite');
    if (persisted.existsSync()) persisted.copySync(copy.path);
    final delegate = _IndexedDbDelegate(
      this,
      NativeDatabase(copy, enableMigrations: false),
    );
    _current = delegate;
    return DelegatedDatabase(delegate);
  }

  /// The page goes away — a reload, the tab closed — without drift closing
  /// its database: the connection's copy is dropped unflushed.
  Future<void> reload() async {
    final current = _current;
    _current = null;
    if (current != null) await current.drop();
  }

  /// The schema version a reload finds (`PRAGMA user_version`: the header's
  /// bytes 60–63); 0 when there is none, as for a database IndexedDB does
  /// not hold at all.
  int get persistedVersion {
    if (!persisted.existsSync()) return 0;
    final header = persisted.readAsBytesSync();
    if (header.length < 64) return 0;
    return ByteData.sublistView(header, 60, 64).getUint32(0);
  }

  /// The tables and indexes a reload finds, by name.
  Future<List<String>> persistedSchema() async {
    if (!persisted.existsSync()) return const [];
    final reader = NativeDatabase(persisted, enableMigrations: false);
    try {
      await reader.ensureOpen(const _PlainUser());
      final rows = await reader.runSelect(
        "SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' "
        'ORDER BY name',
        const [],
      );
      return [for (final row in rows) row['name']! as String];
    } finally {
      await reader.close();
    }
  }

  Future<void> _flush(QueryExecutor copy) async {
    if (persisted.existsSync()) persisted.deleteSync();
    await copy.runCustom("VACUUM INTO '${persisted.path}'");
    flushes++;
  }
}

/// `_WasmDelegate`'s flushing, over a native database on the working copy.
final class _IndexedDbDelegate extends DatabaseDelegate {
  new(this._model, this._copy);

  final IndexedDbModel _model;
  final QueryExecutor _copy;
  var _open = false;
  var _dropped = false;

  @override
  TransactionDelegate get transactionDelegate =>
      const NoTransactionDelegate(start: 'BEGIN IMMEDIATE');

  @override
  late final DbVersionDelegate versionDelegate = _UserVersion(_copy);

  @override
  Future<bool> get isOpen async => _open;

  @override
  Future<void> open(QueryExecutorUser db) async {
    await _copy.ensureOpen(const _PlainUser());
    _open = true;
  }

  @override
  Future<QueryResult> runSelect(String statement, List<Object?> args) async =>
      QueryResult.fromRows(await _copy.runSelect(statement, args));

  @override
  Future<void> runCustom(String statement, List<Object?> args) async {
    // `_WasmDelegate` flushes after the statement; a flush after `BEGIN` is
    // one before it (BEGIN writes nothing), and VACUUM cannot run inside a
    // transaction.
    final begins = statement.trimLeft().toUpperCase().startsWith('BEGIN');
    if (begins) await _flushOutsideTransaction();
    await _copy.runCustom(statement, args);
    if (!begins) await _flushOutsideTransaction();
  }

  @override
  Future<int> runInsert(String statement, List<Object?> args) async {
    final id = await _copy.runInsert(statement, args);
    await _flushOutsideTransaction();
    return id;
  }

  @override
  Future<int> runUpdate(String statement, List<Object?> args) async {
    final rows = await _copy.runUpdate(statement, args);
    await _flushOutsideTransaction();
    return rows;
  }

  @override
  Future<void> runBatched(BatchedStatements statements) async {
    await _copy.runBatched(statements);
    await _flushOutsideTransaction();
  }

  Future<void> _flushOutsideTransaction() async {
    if (_dropped || isInTransaction) return;
    await _model._flush(_copy);
  }

  /// The worker ends: nothing more is flushed.
  Future<void> drop() async {
    _dropped = true;
    await _copy.close();
  }

  @override
  Future<void> close() async {
    // `_WasmDelegate.close` flushes as it closes.
    if (_dropped) return;
    await _flushOutsideTransaction();
    _dropped = true;
    await _copy.close();
  }
}

/// drift's `_SqliteVersionDelegate`: the version is set on the database
/// itself — no flush follows it.
final class _UserVersion extends DynamicVersionDelegate {
  new(this._copy);

  final QueryExecutor _copy;

  @override
  Future<int> get schemaVersion async {
    final rows = await _copy.runSelect('PRAGMA user_version', const []);
    return rows.single.values.single! as int;
  }

  @override
  Future<void> setSchemaVersion(int version) =>
      _copy.runCustom('PRAGMA user_version = $version');
}

/// Opens the working copy as it is: no migration of its own.
final class _PlainUser implements QueryExecutorUser {
  const new();

  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) =>
      Future.value();
}
