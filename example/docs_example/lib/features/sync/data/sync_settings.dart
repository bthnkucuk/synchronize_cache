import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/settings_store.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';

/// The sync panel's switches — automatic sync and its interval, "send right
/// after every change", live updates — for this user on this device.
///
/// Kept in the user's own database, in the same key/value table the
/// device's database has: device A may sync every 15 seconds while device B
/// is off, which is the point of watching them side by side, and every user
/// keeps their own.
final class SyncSettings {
  new(AppDatabase db) : _store = SettingsStore(db, db.appSettings);

  final SettingsStore _store;

  /// The keys, in one place, so a typo cannot make a setting fall back to
  /// its default for ever.
  static const autoSyncEnabledKey = 'sync.auto.enabled';
  static const autoSyncSecondsKey = 'sync.auto.seconds';
  static const pushOnChangeKey = 'sync.push_on_change';
  static const liveUpdatesKey = 'sync.live_updates';

  /// Automatic sync: off, every minute, until the user says otherwise.
  Future<AutoSyncSettings> autoSync() async => AutoSyncSettings(
    enabled: await _store.readBool(autoSyncEnabledKey, orElse: false),
    interval: Duration(
      seconds: await _store.readInt(
        autoSyncSecondsKey,
        orElse: AutoSyncSettings.off.interval.inSeconds,
      ),
    ),
  );

  Future<void> setAutoSync(AutoSyncSettings value) async {
    await _store.writeBool(autoSyncEnabledKey, value: value.enabled);
    await _store.writeInt(autoSyncSecondsKey, value.interval.inSeconds);
  }

  /// Whether a change is sent right after it is made: off until switched on.
  Future<bool> pushOnChange() =>
      _store.readBool(pushOnChangeKey, orElse: false);

  Future<void> setPushOnChange({required bool value}) =>
      _store.writeBool(pushOnChangeKey, value: value);

  /// Whether the backend's live feed is followed: on until switched off.
  Future<bool> liveUpdates() => _store.readBool(liveUpdatesKey, orElse: true);

  Future<void> setLiveUpdates({required bool value}) =>
      _store.writeBool(liveUpdatesKey, value: value);
}
