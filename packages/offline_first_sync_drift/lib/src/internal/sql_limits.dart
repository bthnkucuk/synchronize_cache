import 'package:meta/meta.dart';

/// The most ids this package binds in one statement.
///
/// SQLite builds before 3.32 accept at most 999 variables per statement;
/// statements that bind one per id go through ids in chunks of this size.
const maxSqlVariables = 500;

/// Safely double-quotes a SQLite identifier, escaping embedded `"` characters.
@internal
String quoteSqlIdentifier(String id) => '"${id.replaceAll('"', '""')}"';
