import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/docs/model/docs_search_query.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_search_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `DocsSearchRoute` on its own — ire's route-test contract for a route
/// with query parameters: its URL reads back, the queries are not its
/// identity, `toUri` reflects them, and `updateQueries` (through
/// `setSearch`) fires the notifier and syncs the URL without a history
/// entry.
void main() {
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

  group('DocsSearchRoute', () {
    test('its URL reads back to the same route and the same URL', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final route = DocsSearchRoute.withSearch(
        const DocsSearchQuery(text: 'cursor', sort: SearchSort.recency),
      );
      final parsed = await coordinator.parseRouteFromUri(route.toUri());
      expect(parsed, isA<DocsSearchRoute>());
      expect(parsed!.toUri(), route.toUri());
      expect(route.toUri().toString(), '/docs/search?q=cursor&sort=recency');
    });

    test('the queries are not its identity: two searches are one route', () {
      expect(
        DocsSearchRoute(queries: const {'q': 'a'}),
        DocsSearchRoute(queries: const {'q': 'b', 'sort': 'recency'}),
      );
    });

    test('toUri reflects the queries, and says nothing it need not', () {
      expect(DocsSearchRoute().toUri().toString(), '/docs/search');
      final route = DocsSearchRoute(queries: const {'q': 'cursor'});
      expect(route.toUri().queryParameters, {'q': 'cursor'});
    });

    test('carries the sticky query into its URL', () {
      StickyQuery.configure({'device': 'B'});
      addTearDown(() => StickyQuery.configure(const {}));
      expect(
        DocsSearchRoute(queries: const {'q': 'x'}).toUri().queryParameters,
        {'q': 'x', 'device': 'B'},
      );
    });

    test('setSearch writes through updateQueries: the notifier fires once, '
        'the URL syncs with a replace, and the route on screen is not '
        'navigated to again', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = DocsSearchRoute(queries: const {'q': 'a', 'device': 'B'});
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

    test('setSearch on a search that is not on screen navigates to it', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = DocsSearchRoute();

      route.setSearch(
        coordinator,
        const DocsSearchQuery(sort: SearchSort.recency),
      );

      expect(coordinator.navigated, [same(route)]);
      expect(coordinator.rebuilds, hasLength(1));
      expect(route.search.sort, SearchSort.recency);
    });

    test('resolveFilterRoute finds the search on screen, and nothing '
        'elsewhere', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = DocsSearchRoute();
      coordinator.active = route;
      expect(DocsSearchRoute.resolveFilterRoute(coordinator), same(route));
      coordinator.active = DocsPageRoute(slug: 'testing');
      expect(DocsSearchRoute.resolveFilterRoute(coordinator), isNull);
    });

    test('lives on the docs stack: no layout of its own, so the URL is the '
        "route's own — the coordinator needs no layout fallback", () {
      final route = DocsSearchRoute(queries: const {'q': 'x'});
      expect(route.layout, DocsLayout);
      expect(route, isNot(isA<RouteLayout<AppRoute>>()));
    });
  });
}
