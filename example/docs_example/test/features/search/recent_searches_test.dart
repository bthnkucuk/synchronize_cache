import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/search/cubit/recent_searches_cubit.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// The recent searches: kept in the device's settings table, the last one
/// first, each once whatever its case, at most eight.
void main() {
  late DeviceDatabase db;
  late DeviceSettings settings;
  setUp(() {
    db = DeviceDatabase(NativeDatabase.memory());
    settings = DeviceSettings(db);
  });
  tearDown(() => db.close());

  test(
    'the last search first, each once, the oldest beyond eight gone',
    () async {
      for (var i = 0; i < 10; i++) {
        await settings.rememberSearch('search $i');
      }
      await settings.rememberSearch('  SEARCH 5 ');
      await settings.rememberSearch('');
      final recent = await settings.recentSearches();
      expect(recent, hasLength(DeviceSettings.recentSearchesKept));
      expect(recent.first, 'SEARCH 5');
      expect(recent.where((s) => s.toLowerCase() == 'search 5'), hasLength(1));
      expect(recent, isNot(contains('search 0')));
      expect(recent, isNot(contains('search 1')));
    },
  );

  test('the palette\'s cubit reads, adds and clears them', () async {
    final cubit = RecentSearchesCubit(settings);
    addTearDown(cubit.close);
    await cubit.load();
    expect(cubit.value, isEmpty);
    await cubit.remember('cursor');
    await cubit.remember('outbox');
    expect(cubit.value, ['outbox', 'cursor']);
    await cubit.clear();
    expect(cubit.value, isEmpty);
    expect(await settings.recentSearches(), isEmpty);
  });
}
