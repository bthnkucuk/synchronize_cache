import 'package:meta/meta.dart';

/// "Do not index for a while", counted so that nested pauses behave.
///
/// Every library that indexes derived text has one — an import, a migration
/// or a first sync writes faster than the index can follow, and doing both
/// at once costs more than doing them one after the other. The triggers keep
/// queueing throughout, so nothing is lost by waiting.
@internal
final class PauseSwitch {
  PauseSwitch({required this.onChanged});

  /// Told whenever the answer to [isPaused] changes, so what shows it can
  /// read it again.
  final void Function() onChanged;

  int _depth = 0;

  /// Whether indexing is paused.
  bool get isPaused => _depth > 0;

  /// Asks for one pause.
  void pause() {
    _depth++;
    onChanged();
  }

  /// Gives one pause back, and says whether that was the last one.
  bool resume() {
    if (_depth == 0) return false;
    _depth--;
    onChanged();
    return _depth == 0;
  }
}
