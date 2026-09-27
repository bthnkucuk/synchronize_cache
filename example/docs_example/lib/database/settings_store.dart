import 'package:docs_example/database/tables/app_settings.drift.dart';
import 'package:drift/drift.dart';

/// Reads and writes the key/value settings of one database.
///
/// The same table is in the device's database (theme, who signed in) and in
/// every user's (their sync preferences), so one class serves both: it is
/// given the database and its table.
class SettingsStore {
  new(this._db, this._table);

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

  /// [key] as a flag; [orElse] when it was never written, or holds something
  /// that is not one.
  Future<bool> readBool(String key, {required bool orElse}) async =>
      switch (await read(key)) {
        'true' => true,
        'false' => false,
        _ => orElse,
      };

  Future<void> writeBool(String key, {required bool value}) =>
      write(key, value ? 'true' : 'false');

  /// [key] as a whole number; [orElse] when it was never written, or holds
  /// something that is not one — a setting that cannot be read falls back
  /// instead of throwing.
  Future<int> readInt(String key, {required int orElse}) async =>
      int.tryParse(await read(key) ?? '') ?? orElse;

  Future<void> writeInt(String key, int value) => write(key, '$value');
}
