import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// How far the user's index is — documents, queued, stuck, waiting for
/// their text — as the engine reports it (`watchIndexState()`): what any
/// app would use for a progress line.
final class IndexStateCubit extends CubitSignal<IndexState> {
  new(AppSearch search)
    : super(
        initialState: const IndexState(),
        options: const SignalOptions(name: 'IndexStateCubit'),
      ) {
    _states = search.watchIndexState().listen(
      (state) {
        if (!isClosed) emit(state);
      },
      onError: (Object _) {
        // The line keeps what it last knew.
      },
    );
  }

  late final StreamSubscription<IndexState> _states;

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_states.cancel());
    await super.close();
  }
}
