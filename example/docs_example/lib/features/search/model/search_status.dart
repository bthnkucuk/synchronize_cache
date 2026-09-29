import 'package:docs_example/design/design.dart' show groupDigits;
import 'package:docs_example/features/search/cubit/search_cubit.dart'
    show AppSearchState;
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/model/search_kind.dart';

/// The shortest word the index can match: a query whose words are all
/// shorter is not run at all — the engine says so with
/// `SearchResults.tooShort`, without touching the database.
int get minQueryLength => appSearchConfig.minQueryLength;

/// The line between the search tab's controls and its results, for
/// [state]: how many, how long it took, how many are on screen and which
/// kinds were left out — or why there is nothing yet. The Search lab's
/// scenarios read it too (SR-1, SR-3).
String searchStatusLine(AppSearchState state) {
  final results = state.results;
  if (state.query.text.trim().isEmpty) return 'Type to search';
  if (state.error != null) return 'The search failed';
  if (results == null || state.searching) return 'Searching…';
  if (results.tooShort) return 'Type at least $minQueryLength characters';
  final total = results.total;
  final failed = results.failedKinds.map(SearchKind.labelOf).toList();
  return '${groupDigits(total)} ${total == 1 ? 'result' : 'results'} · '
      '${(results.took.inMicroseconds / 1000).toStringAsFixed(1)} ms'
      // What is on screen, because a limit that counts per kind means
      // "51,024 results", and twenty rows would otherwise look like a bug.
      '${total == results.shown ? '' : ' · showing ${groupDigits(results.shown)}'}'
      // A kind whose index could not be read is not in the results: saying
      // nothing would make "no notes" look like an answer.
      '${failed.isEmpty ? '' : ' · ${failed.join(', ')} left out: their '
                'index is being repaired'}';
}
