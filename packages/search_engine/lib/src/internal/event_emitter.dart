import 'dart:async';

import 'package:search_engine/src/search_events.dart';

/// Reporting for an engine that may have been disposed in the meantime.
extension SearchEventEmitter on StreamController<SearchEvent> {
  /// Adds [event], unless the controller was closed.
  ///
  /// `SearchEngine.dispose()` cannot wait for a pass that is running, and
  /// every batch of one reports what it did. `add` on a closed controller
  /// throws, which would turn "the engine was disposed while it worked" into
  /// a `StateError` out of nowhere. It finishes quietly instead.
  void emit(SearchEvent event) {
    if (!isClosed) add(event);
  }
}
