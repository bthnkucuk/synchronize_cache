import 'package:drift/drift.dart';

import '../database/database.dart';

/// Reads and writes key/value settings.
///
/// The sync preferences are stored in the signed-in user's database on this
/// device, so device A can have automatic sync off while device B polls
/// every 15 seconds — which is the whole point of being able to watch them
/// side by side — and each user keeps their own. The device's own settings
/// (who signed in last) use the same table in the device's database; see
/// `DeviceSettings`.
class SettingsRepository {
  /// The settings of the user whose database [db] is.
  SettingsRepository(AppDatabase db) : this.of(db, db.appSettings);

  /// The settings in [table] of any database that has one.
  SettingsRepository.of(this._db, this._table);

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

  Future<bool> readBool(String key, {required bool orElse}) async =>
      switch (await read(key)) {
        'true' => true,
        'false' => false,
        _ => orElse,
      };

  Future<void> writeBool(String key, {required bool value}) =>
      write(key, value ? 'true' : 'false');

  Future<int> readInt(String key, {required int orElse}) async =>
      int.tryParse(await read(key) ?? '') ?? orElse;

  Future<void> writeInt(String key, int value) => write(key, '$value');
}

/// The keys the sync panel stores. Kept together so a typo cannot make a
/// setting silently fall back to its default forever.
abstract final class SettingKeys {
  static const autoSyncEnabled = 'sync.auto.enabled';
  static const autoSyncSeconds = 'sync.auto.seconds';
  static const pushOnChange = 'sync.push_on_change';
  static const liveUpdates = 'sync.live_updates';
}
