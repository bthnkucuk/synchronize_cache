import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The searches of the docs that led somewhere on this device, the last
/// one first: what the search palette offers before anything is typed.
///
/// Kept in the device's settings table ([DeviceSettings.recentSearches]),
/// at most [DeviceSettings.recentSearchesKept] of them. A search is
/// remembered when one of its results is opened — a search that found
/// nothing, or was left, is not worth offering again.
final class RecentSearchesCubit extends CubitSignal<List<String>> {
  new(this._settings)
    : super(
        initialState: const [],
        options: const SignalOptions(name: 'RecentSearchesCubit'),
      );

  final DeviceSettings _settings;

  /// Reads the list.
  Future<void> load() => _guard(_settings.recentSearches);

  /// [text] led somewhere: it goes first.
  Future<void> remember(String text) =>
      _guard(() => _settings.rememberSearch(text));

  /// Forgets them all.
  Future<void> clear() async {
    emit(const []);
    await _guard(() async {
      await _settings.clearRecentSearches();
      return const [];
    });
  }

  Future<void> _guard(Future<List<String>> Function() read) async {
    try {
      final searches = await read();
      if (!isClosed) emit(searches);
    } on Object catch (error, stackTrace) {
      if (!isClosed) emitError(error, stackTrace);
    }
  }
}
