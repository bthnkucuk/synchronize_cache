/// What SQLite said when a statement failed: the error and its result code,
/// read from what drift hands over.
///
/// An SQLite error reaches the engine in one of three shapes:
///  * package:sqlite3's `SqliteException`, from a native database in the
///    same isolate;
///  * drift's `DriftRemoteException`, from a database behind a drift isolate
///    or a web worker, whose `remoteCause` is that exception — or only its
///    text, where the protocol serializes it (the web's older protocol, an
///    isolate with `serialize: true`);
///  * either of them as the `cause` of drift's `CouldNotRollBackException`,
///    when SQLite rolled the transaction back by itself (a full disk, an I/O
///    error) and drift's `ROLLBACK` found no transaction left to end.
///
/// Each of them reads `SqliteException(<extended result code>): …`, and the
/// core does not depend on package:sqlite3 (drift does), so the code is read
/// from that text.
library;

import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:offline_first_sync_drift/src/exceptions.dart';

/// SQLITE_CONSTRAINT: a statement broke a constraint — UNIQUE, NOT NULL,
/// CHECK, FOREIGN KEY, PRIMARY KEY. SQLite undoes that statement and nothing
/// else.
const sqliteConstraint = 19;

/// An SQLite error: the error itself, drift's `CouldNotRollBackException`
/// taken off; its extended result code; the stack trace it was thrown with.
typedef SqliteError = ({
  Object error,
  int extendedCode,
  StackTrace? stackTrace,
});

final _sqliteException = RegExp(r'^SqliteException\((\d+)\)');

/// The SQLite error [error] is, or was caused by — through drift's
/// `CouldNotRollBackException` and the `cause` of a [SyncException]; null when
/// it is not one.
SqliteError? sqliteErrorOf(Object? error, [StackTrace? stackTrace]) {
  Object? current = error;
  var trace = stackTrace;
  for (var depth = 0; current != null && depth < 8; depth++) {
    final match = _sqliteException.firstMatch('$current');
    if (match != null) {
      return (
        error: current,
        extendedCode: int.parse(match.group(1)!),
        stackTrace: trace,
      );
    }
    switch (current) {
      case CouldNotRollBackException(:final cause, :final originalStackTrace):
        current = cause;
        trace = originalStackTrace;
      case SyncException(:final cause, stackTrace: final causeTrace):
        current = cause;
        trace = causeTrace ?? trace;
      default:
        return null;
    }
  }
  return null;
}

/// The primary result code of the SQLite error [error] is, or was caused by;
/// null when it is not one.
int? sqliteResultCodeOf(Object? error) {
  final code = sqliteErrorOf(error)?.extendedCode;
  return code == null ? null : code & 0xff;
}

/// The name of SQLite's primary result code [extendedCode] carries
/// (`SQLITE_FULL` for 13); `SQLITE_<code>` for one SQLite does not define.
String sqliteCodeName(int extendedCode) {
  final primary = extendedCode & 0xff;
  return primary < _primaryCodes.length
      ? 'SQLITE_${_primaryCodes[primary]}'
      : 'SQLITE_$primary';
}

/// SQLite's primary result codes, by number
/// (https://sqlite.org/rescode.html).
const _primaryCodes = [
  'OK',
  'ERROR',
  'INTERNAL',
  'PERM',
  'ABORT',
  'BUSY',
  'LOCKED',
  'NOMEM',
  'READONLY',
  'INTERRUPT',
  'IOERR',
  'CORRUPT',
  'NOTFOUND',
  'FULL',
  'CANTOPEN',
  'PROTOCOL',
  'EMPTY',
  'SCHEMA',
  'TOOBIG',
  'CONSTRAINT',
  'MISMATCH',
  'MISUSE',
  'NOLFS',
  'AUTH',
  'FORMAT',
  'RANGE',
  'NOTADB',
  'NOTICE',
  'WARNING',
];

/// The first line of [error]'s text: an SQLite error carries its statement
/// and every parameter after it — kilobytes, for a page of rows.
String firstLineOf(Object error) => '$error'.split('\n').first;
