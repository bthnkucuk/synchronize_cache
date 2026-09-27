import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/overlay_route.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `SearchRoute` on its own — ire's route-test contract for a route with
/// query parameters: its URL reads back, the queries are not its identity,
/// `toUri` reflects them, and `updateQueries` (through `setSearch`) fires
/// the notifier and syncs the URL without a history entry. Moved over from
/// the docs' search page, whose codec the palette keeps.
void main() {
  tearDown(SearchRoute.forgetLast);

  group('the search codec', () {
    test('reads the text and the order, the defaults when they are '
        'missing', () {
      expect(DocsSearchQuery.fromQueries(const {}), const DocsSearchQuery());
      expect(
        DocsSearchQuery.fromQueries(const {'q': 'cursor', 'sort': 'recency'}),
        const DocsSearchQuery(text: 'cursor', sort: SearchSort.recency),
      );
      expect(
        DocsSearchQuery.fromQueries(const {'sort': 'nonsense'}).sort,
        SearchSort.relevance,
      );
    });

    test('writes only what is not a default, over the keys it does not '
        'own', () {
      const base = {'device': 'B', 'q': 'old', 'sort': 'recency'};
      expect(const DocsSearchQuery(text: 'new').applyToQueries(base), {
        'device': 'B',
        'q': 'new',
      });
      expect(const DocsSearchQuery().applyToQueries(const {}), isEmpty);
    });

    test('round-trips through the queries', () {
      const search = DocsSearchQuery(
        text: 'ındexeddb',
        sort: SearchSort.recency,
      );
      expect(
        DocsSearchQuery.fromQueries(search.applyToQueries(const {})),
        search,
      );
    });
  });

  group('SearchRoute', () {
    late AppCoordinator coordinator;
    setUpAll(() => coordinator = AppCoordinator());

    test('its URL reads back to the same route and the same URL — with a '
        'search and without one', () async {
      for (final (route, url) in [
        (SearchRoute(), '/search'),
        (
          SearchRoute.withSearch(
            const DocsSearchQuery(text: 'cursor', sort: SearchSort.recency),
          ),
          '/search?q=cursor&sort=recency',
        ),
      ]) {
        expect(route.toUri().toString(), url);
        final parsed = await coordinator.parseRouteFromUri(route.toUri());
        expect(parsed, isA<SearchRoute>());
        expect(parsed!.toUri(), route.toUri());
      }
    });

    test('the old address of the docs search opens the palette, whose URL '
        'is its own', () async {
      final parsed = await coordinator.parseRouteFromUri(
        Uri.parse('/docs/search?q=cursor&sort=recency'),
      );
      expect(parsed, isA<SearchRoute>());
      expect(parsed!.toUri().toString(), '/search?q=cursor&sort=recency');
    });

    test('the queries are not its identity: two searches are one route', () {
      expect(
        SearchRoute(queries: const {'q': 'a'}),
        SearchRoute(queries: const {'q': 'b', 'sort': 'recency'}),
      );
      expect(SearchRoute(queries: const {'q': 'a'}).props, isEmpty);
    });

    test('carries the sticky query into its URL', () {
      StickyQuery.configure({'device': 'B'});
      addTearDown(() => StickyQuery.configure(const {}));
      expect(SearchRoute(queries: const {'q': 'x'}).toUri().queryParameters, {
        'q': 'x',
        'device': 'B',
      });
    });

    test('setSearch writes through updateQueries: the notifier fires once, '
        'the URL syncs with a replace, and the route on screen is not '
        'navigated to again', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = SearchRoute(queries: const {'q': 'a', 'device': 'B'});
      coordinator.active = route;
      var fired = 0;
      route.queryNotifier.addListener(() => fired++);

      route.setSearch(coordinator, route.search.copyWith(text: 'b'));

      expect(fired, 1);
      expect(route.queries, {'q': 'b', 'device': 'B'});
      expect(route.toUri().queryParameters['q'], 'b');
      expect(coordinator.rebuilds, [NavigationHistoryIntent.replace]);
      expect(coordinator.navigated, isEmpty);
    });

    test('a palette that was closed writes nothing: a late keystroke cannot '
        'open it again', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = SearchRoute(queries: const {'q': 'a'});
      route.onDidPop(null, coordinator);

      route.setSearch(coordinator, const DocsSearchQuery(text: 'b'));

      expect(coordinator.navigated, isEmpty);
      expect(coordinator.rebuilds, isEmpty);
    });

    test('lies on the root stack, over the shell, as an overlay with a deep '
        'link of its own and the landing page beneath a cold link', () {
      final route = SearchRoute();
      expect(route.layout, isNull);
      expect(route, isA<RouteOverlay>());
      expect(route.deeplinkStrategy, DeeplinkStrategy.custom);
      expect(route.underneath, isA<LandingRoute>());
      expect(route, isNot(isA<RouteLayout<AppRoute>>()));
    });

    test('reopens with the last search of the run', () {
      expect(SearchRoute.reopen().queries, isEmpty);
      final route = SearchRoute();
      route.queryNotifier.value = const {'q': 'cursor', 'sort': 'recency'};
      expect(
        SearchRoute.reopen().search,
        const DocsSearchQuery(text: 'cursor', sort: SearchSort.recency),
      );
    });
  });
}
