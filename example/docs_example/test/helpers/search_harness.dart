import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:http/http.dart' as http;
import 'package:search_engine/search_engine.dart';

/// The user a test's search is started for.
const testUser = 'alice';

/// An [AppSearch] wired the way a session wires it, with two differences:
/// the debounce is short enough for a test to wait for one pass, and a
/// failed document is due again at once instead of in seconds.
///
/// [client] answers the attachment downloads without a server.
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

/// Completes with the next indexing pass the engine finishes. Call it
/// *before* the write that should set the pass off: `events` is a broadcast
/// stream, and an event nobody listened for is gone.
Future<IndexingCompleted> nextPass(
  AppSearch search, {
  Duration timeout = const Duration(seconds: 5),
}) => search.events
    .where((event) => event is IndexingCompleted)
    .cast<IndexingCompleted>()
    .first
    .timeout(timeout);

/// The ids [text] finds, in the order the engine returned them.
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
