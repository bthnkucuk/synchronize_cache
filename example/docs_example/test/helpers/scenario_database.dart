import 'package:docs_example/database/database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// What a scenario opens besides its scratch database
/// (`ScenarioContext.openDatabase`), in memory — with [interceptor] on it
/// when one is given, which is how a probe counts transactions. [name] says
/// which it would have been.
AppDatabase openScenarioTestDatabase({
  required String name,
  QueryInterceptor? interceptor,
}) {
  final memory = NativeDatabase.memory();
  return AppDatabase(
    interceptor == null ? memory : memory.interceptWith(interceptor),
  );
}
