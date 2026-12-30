import 'package:bloc_signals_hydrate/bloc_signals_hydrate.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// The theme as a hydrated cubit: light or dark and nothing else, one tap
/// to the other, and remembered — read back, synchronously, by the next
/// cubit made on the same storage.
void main() {
  late MemoryHydratedStorage storage;
  setUp(() => storage = MemoryHydratedStorage());
  tearDown(HydratedStorage.reset);

  ThemeModeCubit cubit() {
    final cubit = ThemeModeCubit(storage: storage);
    addTearDown(cubit.close);
    return cubit;
  }

  test('it starts light — the paper — when nothing is remembered', () {
    expect(cubit().value, ThemeMode.light);
  });

  test('the toggle flips light and dark, and nothing else', () {
    final theme = cubit();
    final seen = <ThemeMode>[];
    for (var i = 0; i < 4; i++) {
      theme.toggle();
      seen.add(theme.value);
    }
    expect(seen, [
      ThemeMode.dark,
      ThemeMode.light,
      ThemeMode.dark,
      ThemeMode.light,
    ]);
    expect(seen, isNot(contains(ThemeMode.system)));
  });

  test('the mode survives the cubit: the next one on the same storage is '
      'dark as it is made, before anything is awaited', () async {
    final first = cubit()..toggle();
    expect(first.value, ThemeMode.dark);
    expect(storage.read(ThemeModeCubit.storageKey), 'dark');
    await first.close();

    final second = cubit();
    expect(second.value, ThemeMode.dark);
    second.toggle();
    await second.close();
    expect(cubit().value, ThemeMode.light);
  });

  test('the app\'s storage is used when none is given', () {
    HydratedStorage.storage = storage;
    storage.write(ThemeModeCubit.storageKey, 'dark');
    final theme = ThemeModeCubit();
    addTearDown(theme.close);
    expect(theme.value, ThemeMode.dark);
  });

  test('what it cannot read — a system mode, anything else — is light', () {
    for (final stored in <Object>['system', 42, 'sepia']) {
      storage.write(ThemeModeCubit.storageKey, stored);
      expect(cubit().value, ThemeMode.light, reason: '$stored');
    }
  });

  test('it is kept under a name of its own, which a minified build does '
      'not change', () {
    final theme = cubit();
    expect(theme.storageToken, 'theme_mode');
  });
}
