import 'package:drift/drift.dart';

import 'package:docs_example/database/tables/app_settings.drift.dart';

/// Reads and writes the key/value settings of one database.
///
/// The same table is in the device's database (theme, who signed in) and in
/// every user's (their sync preferences), so one class serves both: it is
/// given the database and its table.
class SettingsStore {
  SettingsStore(this._db, this._table);

  final GeneratedDatabase _db;
  final $AppSettingsTable _table;

  Future<String?> read(String key) async {
    final row = await (_db.select(
      _table,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> write(String key, String value) async {
    await _db
        .into(_table)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: key, value: value),
        );
  }

  /// Removes [key]; reading it afterwards gives `null`.
  Future<void> remove(String key) async {
    await (_db.delete(_table)..where((s) => s.key.equals(key))).go();
  }
}
