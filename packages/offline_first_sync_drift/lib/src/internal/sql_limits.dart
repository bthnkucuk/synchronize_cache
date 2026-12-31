import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/exceptions.dart';
import 'package:offline_first_sync_drift/src/internal/sqlite_errors.dart';

/// Executes [action], translating raw database errors into [DatabaseException]
/// while letting [ArgumentError] and [SyncException] propagate unchanged and
/// unwrapping Drift's [CouldNotRollBackException] to preserve the underlying
/// SQLite error code and cause.
@internal
Future<T> guardDb<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on ArgumentError {
    rethrow;
  } on SyncException {
    rethrow;
  } on CouldNotRollBackException catch (e, st) {
    final sqlite = sqliteErrorOf(e, st);
    final detail = sqlite == null
        ? '${e.cause}'
        : '${sqliteCodeName(sqlite.extendedCode)}: '
              '${firstLineOf(sqlite.error)}';
    throw DatabaseException(
      'Database operation failed ($detail)',
      sqlite?.error ?? e.cause,
      sqlite?.stackTrace ?? e.originalStackTrace,
    );
  } catch (e, st) {
    throw DatabaseException.fromError(e, st);
  }
}

/// The most ids this package binds in one statement.
///
/// SQLite builds before 3.32 accept at most 999 variables per statement;
/// statements that bind one per id go through ids in chunks of this size.
const maxSqlVariables = 500;

/// Safely double-quotes a SQLite identifier, escaping embedded `"` characters.
@internal
String quoteSqlIdentifier(String id) => '"${id.replaceAll('"', '""')}"';

/// Returns `count` comma-separated `?` SQL bind placeholders.
@internal
String sqlPlaceholders(int count) => List.filled(count, '?').join(', ');

/// Appends a sorted `column IN (?, ...)` clause and matching string variables
/// for [kinds] to [whereParts] and [variables].
///
/// When [suppressIndex] is true, prefixes [column] with unary `+` so SQLite
/// keeps `kind` off index selection (e.g. to preserve `idx_sync_outbox_ts`
/// dispatch order or `idx_sync_outbox_try_kind` range seeks).
@internal
void addKindsInClause(
  List<String> whereParts,
  List<Variable<Object>> variables,
  Set<String> kinds, {
  String column = TableColumns.kind,
  bool suppressIndex = false,
}) {
  final sorted = kinds.toList(growable: false)..sort();
  final expr = suppressIndex ? '+$column' : column;
  whereParts.add('$expr IN (${sqlPlaceholders(sorted.length)})');
  for (final kind in sorted) {
    variables.add(Variable.withString(kind));
  }
}

/// Decodes a nullable JSON object string stored in SQLite, returning `null`
/// when [text] is `null`.
@internal
Map<String, Object?>? decodeJsonMap(String? text) =>
    text == null ? null : jsonDecode(text) as Map<String, Object?>;

/// Decodes a nullable JSON string-array column stored in SQLite into a `Set`,
/// returning `null` when [text] is `null`.
@internal
Set<String>? decodeStringSet(String? text) => text == null
    ? null
    : (jsonDecode(text) as List<Object?>).cast<String>().toSet();
