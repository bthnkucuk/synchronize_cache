import 'package:drift/wasm.dart';

import 'package:docs_example/database/web_options.dart';

/// Deletes the database [name] from the browser — IndexedDB or OPFS,
/// wherever drift put it — through drift's own probe of the storages.
/// Nothing happens when there is none.
///
/// Must not be called while the database is open: drift's worker refuses to
/// delete a database it has a connection to.
Future<void> deleteDatabaseNamed(String name) async {
  final probe = await WasmDatabase.probe(
    sqlite3Uri: webDatabaseOptions.sqlite3Wasm,
    driftWorkerUri: webDatabaseOptions.driftWorker,
    // IndexedDB cannot be listed; naming the database makes drift look for
    // it there too.
    databaseName: name,
  );
  for (final existing in probe.existingDatabases) {
    if (existing.$2 == name) await probe.deleteDatabase(existing);
  }
}
