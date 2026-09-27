import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:flutter/material.dart' show ThemeMode;

/// Light, dark, or whatever the system says — remembered on this device.
final class ThemeModeCubit extends CubitSignal<ThemeMode> {
  new({required ThemeMode initial, required this._save})
    : super(initialState: initial);

  /// The mode this device chose last, read before the first frame so the
  /// app never flashes the other theme; the system's when nothing was
  /// chosen or the device's database cannot be read.
  static Future<ThemeModeCubit> load(DeviceSettings settings) async {
    var initial = ThemeMode.system;
    try {
      initial = await settings.themeMode();
    } on Object catch (error, stackTrace) {
      log(
        LogTopic.state,
        'The theme could not be read; following the system',
        level: LogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
    }
    return ThemeModeCubit(initial: initial, save: settings.setThemeMode);
  }

  final Future<void> Function(ThemeMode mode) _save;

  /// System, then light, then dark, then the system again: the one button
  /// in the app bar.
  Future<void> cycle() => select(switch (value) {
    ThemeMode.system => ThemeMode.light,
    ThemeMode.light => ThemeMode.dark,
    ThemeMode.dark => ThemeMode.system,
  });

  /// Switches to [mode] at once and remembers it.
  Future<void> select(ThemeMode mode) async {
    emit(mode);
    try {
      await _save(mode);
    } on Object catch (error, stackTrace) {
      emitError(error, stackTrace);
    }
  }
}
