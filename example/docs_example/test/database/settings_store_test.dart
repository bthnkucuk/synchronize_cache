import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/settings_store.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_database.dart';

/// The sync panel's switches survive a reload — for this user, on this
/// device.
void main() {
  late AppDatabase db;
  late SettingsStore store;
  late SyncSettings settings;

  setUp(() {
    db = createTestDatabase();
    store = SettingsStore(db, db.appSettings);
    settings = SyncSettings(db);
  });

  tearDown(() => db.close());

  test('an unknown key falls back to the default', () async {
    expect(await store.read('nope'), isNull);
    expect(await store.readBool('nope', orElse: true), isTrue);
    expect(await store.readInt('nope', orElse: 60), 60);
  });

  test('a value that is not what was asked for falls back instead of '
      'throwing', () async {
    await store.write(SyncSettings.autoSyncSecondsKey, 'soon');
    await store.write(SyncSettings.pushOnChangeKey, 'maybe');

    expect(
      await store.readInt(SyncSettings.autoSyncSecondsKey, orElse: 60),
      60,
    );
    expect(
      await store.readBool(SyncSettings.pushOnChangeKey, orElse: false),
      isFalse,
    );
  });

  test('writing the same key twice replaces it', () async {
    await store.writeInt(SyncSettings.autoSyncSecondsKey, 15);
    await store.writeInt(SyncSettings.autoSyncSecondsKey, 300);

    expect(
      await store.readInt(SyncSettings.autoSyncSecondsKey, orElse: 60),
      300,
    );
    expect(await db.select(db.appSettings).get(), hasLength(1));
  });

  test('a new user on a device starts from the defaults: automatic sync '
      'off, changes wait for a sync, live updates on', () async {
    expect(await settings.autoSync(), AutoSyncSettings.off);
    expect(await settings.pushOnChange(), isFalse);
    expect(await settings.liveUpdates(), isTrue);
  });

  test('the switches read back what was set', () async {
    const every15 = AutoSyncSettings(
      enabled: true,
      interval: Duration(seconds: 15),
    );
    await settings.setAutoSync(every15);
    await settings.setPushOnChange(value: true);
    await settings.setLiveUpdates(value: false);

    expect(await settings.autoSync(), every15);
    expect(await settings.pushOnChange(), isTrue);
    expect(await settings.liveUpdates(), isFalse);
  });

  test("another user's database starts from the defaults", () async {
    final other = createTestDatabase();
    addTearDown(other.close);
    await settings.setPushOnChange(value: true);

    expect(await SyncSettings(other).pushOnChange(), isFalse);
  });
}
