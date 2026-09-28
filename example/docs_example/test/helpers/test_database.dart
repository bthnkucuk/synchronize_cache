import 'package:docs_example/database/database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// A user's database, in memory: a native SQLite, so not on the web.
AppDatabase createTestDatabase() => AppDatabase(NativeDatabase.memory());

/// [createTestDatabase], with every read taking a few milliseconds — as a
/// browser's database does, behind its worker. An engine's event is then
/// heard before the future of the run that sent it completes, the order
/// the demo meets in a browser; an in-memory SQLite answers so quickly that
/// the order may be the other way round.
AppDatabase createSlowTestDatabase({
  Duration perRead = const Duration(milliseconds: 5),
}) => AppDatabase(NativeDatabase.memory().interceptWith(_SlowReads(perRead)));

final class _SlowReads extends QueryInterceptor {
  new(this._perRead);

  final Duration _perRead;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    await Future<void>.delayed(_perRead);
    return super.runSelect(executor, statement, args);
  }
}
