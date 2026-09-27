import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/search/app_search.dart';

/// The user a test's search is started for — the one a session would
/// start it for.
const testUser = 'alice';

/// An [AppSearch] wired the way the app wires it, with two differences: the
/// debounce is short enough for a test to wait for one pass, and a failed
/// document is due again at once instead of in seconds.
///
/// Pass [client] to answer the attachment downloads without a server.
AppSearch createTestSearch(
  AppDatabase db, {
  http.Client? client,
  Duration debounce = const Duration(milliseconds: 20),
  int maxTryCount = 5,
}) => AppSearch(
  db,
  client: client,
  config: appSearchConfig.copyWith(
    indexDebounce: debounce,
    maxTryCount: maxTryCount,
    backoffMin: Duration.zero,
    backoffMax: Duration.zero,
  ),
);

/// Completes with the next indexing pass the engine finishes.
///
/// Call it *before* the write that should set the pass off: `events` is a
/// broadcast stream, so an event that arrives before anybody listens is gone.
/// This is how a test waits for the engine's own timer without sleeping for
/// a duration somebody guessed.
Future<IndexingCompleted> nextPass(
  AppSearch search, {
  Duration timeout = const Duration(seconds: 5),
}) => search.events
    .where((event) => event is IndexingCompleted)
    .cast<IndexingCompleted>()
    .first
    .timeout(timeout);

/// The ids [text] returns, in the order the engine returned them.
Future<List<String>> hitIds(
  AppSearch search,
  String text, {
  Set<String>? kinds,
  Set<String>? scopes,
  SearchSort sort = SearchSort.relevance,
  int limit = 50,
}) async {
  final results = await search.search(
    SearchQuery(
      text: text,
      kinds: kinds,
      scopes: scopes,
      sort: sort,
      limit: limit,
    ),
  );
  return [for (final hit in results.hits) hit.id];
}
