import 'package:bloc_signals_hydrate/bloc_signals_hydrate.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Light or dark — the paper, or the print as a negative — remembered on
/// this device. Nothing follows the system: the reader picks, and one tap
/// takes the other.
///
/// A `HydratedCubitSignal`: the mode is read from its storage while the
/// cubit is made — synchronously, so the first frame is already in the
/// chosen theme — and written back with every change. The storage is the
/// app's (`HydratedStorage.storage`, SharedPreferences — the browser's
/// localStorage on the web — set up by `bootstrap` before `runApp`), or the
/// one a test gives it.
final class ThemeModeCubit extends HydratedCubitSignal<ThemeMode> {
  /// Light unless the storage remembers dark — or [initial] where nothing
  /// is remembered. There is no system mode: [initial] is light or dark.
  new({super.storage, ThemeMode initial = ThemeMode.light})
    : assert(initial != ThemeMode.system, 'Light or dark, not the system'),
      super(
        initialState: initial,
        options: const SignalOptions(name: 'ThemeModeCubit'),
      );

  /// Where the mode is kept. Not the class's name, which a release build
  /// for the web minifies — a new build would forget every choice.
  static const storageKey = 'theme_mode';

  @override
  String get storagePrefix => storageKey;

  /// The other mode.
  void toggle() =>
      emit(value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);

  @override
  ThemeMode? fromJson(dynamic json) => switch (json) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => null,
  };

  @override
  dynamic toJson(ThemeMode state) => state.name;
}
