// How the engine reads an SQLite error out of what drift hands over: the
// exception itself, a `DriftRemoteException` (whose text is the remote
// exception's, or only its text where the protocol serializes it), and either
// one as the cause of a `CouldNotRollBackException` (edge-cases round, LS3).
// The engine-level side — a pull on a full disk, a constraint behind a drift
// isolate — is in `edge_cases_test.dart`.
import 'package:drift/drift.dart' show CouldNotRollBackException;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift/src/internal/sqlite_errors.dart';
import 'package:test/test.dart';

const _full =
    'SqliteException(13): while executing statement, database or disk is '
    'full, database or disk is full (code 13)\n  Causing statement: INSERT';
const _unique =
    'SqliteException(2067): while executing statement, UNIQUE constraint '
    'failed: test_items.name, constraint failed (code 2067)';

void main() {
  test('names the primary result code of an extended one', () {
    expect(sqliteCodeName(13), 'SQLITE_FULL');
    expect(sqliteCodeName(2067), 'SQLITE_CONSTRAINT');
    expect(sqliteCodeName(275), 'SQLITE_CONSTRAINT');
    expect(sqliteCodeName(266), 'SQLITE_IOERR');
    expect(sqliteCodeName(99), 'SQLITE_99');
  });

  test('reads the code from the text, which every shape of the error has', () {
    expect(sqliteErrorOf(_unique)?.extendedCode, 2067);
    expect(sqliteResultCodeOf(_unique), sqliteConstraint);
    expect(sqliteResultCodeOf(_full), 13);
  });

  test("takes drift's CouldNotRollBackException off: what failed is its "
      'cause, not the ROLLBACK that found no transaction', () {
    final trace = StackTrace.current;
    final error = CouldNotRollBackException(
      _full,
      trace,
      'SqliteException(1): while executing, cannot rollback - no '
      'transaction is active, SQL logic error (code 1)',
    );

    final sqlite = sqliteErrorOf(error)!;

    expect(sqlite.extendedCode, 13);
    expect(sqlite.error, _full);
    expect(sqlite.stackTrace, same(trace));
  });

  test("follows a SyncException's cause", () {
    expect(
      sqliteResultCodeOf(const DatabaseException('the page', _unique)),
      sqliteConstraint,
    );
  });

  test('anything else is not an SQLite error', () {
    expect(sqliteErrorOf(StateError('no')), isNull);
    expect(sqliteErrorOf('a SqliteException(13) further on'), isNull);
    expect(sqliteResultCodeOf(null), isNull);
    expect(sqliteErrorOf(const NetworkException('offline')), isNull);
  });

  test('the first line of an error: not its statement and parameters', () {
    expect(firstLineOf(_full), startsWith('SqliteException(13)'));
    expect(firstLineOf(_full), isNot(contains('INSERT')));
  });
}
