import 'package:drift_flutter/drift_flutter.dart';

/// Where a browser finds SQLite and drift's worker: `web/sqlite3.wasm` and
/// `web/drift_worker.js`, served next to the app. Used by every database of
/// the app, and by the deletion of one.
final webDatabaseOptions = DriftWebOptions(
  sqlite3Wasm: Uri.parse('sqlite3.wasm'),
  driftWorker: Uri.parse('drift_worker.js'),
);
