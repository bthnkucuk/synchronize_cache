import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the engine said last: the batch under way, what the last pass did,
/// the last document it could not index.
@immutable
final class SearchLabEvents {
  const new({this.indexing, this.lastPass, this.lastFailure});

  /// The batch under way, for the bar; `null` between passes.
  final IndexingProgress? indexing;

  /// What the last pass did, in words.
  final String? lastPass;

  /// The last document the engine could not index, in words.
  final String? lastFailure;

  @override
  bool operator ==(Object other) =>
      other is SearchLabEvents &&
      identical(other.indexing, indexing) &&
      other.lastPass == lastPass &&
      other.lastFailure == lastFailure;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(indexing), lastPass, lastFailure);
}

/// The Search lab's reading of `SearchEngine.events` — the numbers about
/// indexing are not measured by the lab at all: they are what any app would
/// use for a progress bar.
final class SearchLabEventsCubit extends CubitSignal<SearchLabEvents> {
  new(AppSearch search)
    : super(
        initialState: const SearchLabEvents(),
        options: const SignalOptions(name: 'SearchLabEventsCubit'),
      ) {
    _events = search.events.listen(_onEvent);
  }

  late final StreamSubscription<SearchEvent> _events;

  void _onEvent(SearchEvent event) {
    if (isClosed) return;
    final now = value;
    switch (event) {
      case IndexingProgress():
        emit(
          SearchLabEvents(
            indexing: event,
            lastPass: now.lastPass,
            lastFailure: now.lastFailure,
          ),
        );
      case IndexingCompleted(:final stats, :final took):
        emit(
          SearchLabEvents(
            lastPass:
                'Last pass: ${stats.indexed} indexed, ${stats.removed} '
                'removed, ${stats.failed} failed in ${took.inMilliseconds} ms.',
            lastFailure: now.lastFailure,
          ),
        );
      case DocumentFailedEvent(:final kind, :final id, :final stage):
        emit(
          SearchLabEvents(
            indexing: now.indexing,
            lastPass: now.lastPass,
            lastFailure:
                'Last failure: $kind/$id at the ${stage.name} stage, '
                '${event.isEnvironmental ? 'for reasons it is not to blame for' : 'because of the row itself'}'
                '${event.willRetry ? ' — it will be tried again.' : ' — it is stuck now.'}',
          ),
        );
      case IndexingFailuresSuppressed(:final suppressed):
        emit(
          SearchLabEvents(
            indexing: now.indexing,
            lastPass: now.lastPass,
            lastFailure:
                '$suppressed further failures of this pass were not '
                'reported one by one.',
          ),
        );
      case RebuildStarted(:final kinds, :final reason):
        emit(
          SearchLabEvents(
            indexing: now.indexing,
            lastPass: 'Rebuilding ${kinds.join(', ')} (${reason.name})…',
            lastFailure: now.lastFailure,
          ),
        );
      case IndexingStarted() || IndexingErrorEvent():
        break;
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_events.cancel());
    await super.close();
  }
}
