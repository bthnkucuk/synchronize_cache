import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/search/widgets/search_shortcuts.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `/logs` on its own — ire's route-test contract for a route with query
/// parameters: its URL reads back with every filter, the queries are not
/// its identity, and `setLogs` writes through `updateQueries` without a
/// history entry. A line's sheet and the clear confirm are routes over it.
void main() {
  group('the log codec', () {
    test('reads every filter, and the defaults when they are missing', () {
      expect(LogsQuery.fromQueries(const {}), const LogsQuery());
      expect(
        LogsQuery.fromQueries(const {
          'q': 'quokka',
          'levels': 'error warning',
          'types': 'sync,route',
          'since': '5m',
          'order': 'oldest',
          'page': '3',
        }),
        const LogsQuery(
          text: 'quokka',
          levels: {'error', 'warning'},
          types: {'route', 'sync'},
          since: LogsSince.minutes5,
          order: LogsOrder.oldest,
          page: 3,
        ),
      );
      expect(
        LogsQuery.fromQueries(const {'since': 'never', 'page': '-2'}),
        const LogsQuery(),
      );
    });

    test('writes only what is not a default — the levels most severe '
        'first — over the keys it does not own', () {
      expect(const LogsQuery().applyToQueries(const {'device': 'B'}), {
        'device': 'B',
      });
      expect(
        const LogsQuery(
          levels: {'info', 'error'},
          types: {'sync', 'route'},
          since: LogsSince.session,
          page: 2,
        ).applyToQueries(const {}),
        {
          'levels': 'error info',
          'types': 'route sync',
          'since': 'session',
          'page': '2',
        },
      );
    });

    test('a chip picked goes back to the first page; picked again, it '
        'goes', () {
      const query = LogsQuery(page: 3);
      final picked = query.toggleLevel('error');
      expect(picked.levels, {'error'});
      expect(picked.page, 1);
      expect(picked.toggleLevel('error').levels, isEmpty);
      expect(query.toggleType('sync').types, {'sync'});
    });

    test('the windows of time', () {
      final now = DateTime(2026, 9, 28, 12);
      final start = DateTime(2026, 9, 28, 9);
      expect(
        LogsSince.minutes5.from(now: now, sessionStart: start),
        DateTime(2026, 9, 28, 11, 55),
      );
      expect(
        LogsSince.hour.from(now: now, sessionStart: start),
        DateTime(2026, 9, 28, 11),
      );
      expect(LogsSince.session.from(now: now, sessionStart: start), start);
      expect(LogsSince.all.from(now: now, sessionStart: start), isNull);
    });
  });

  group('LogsRoute', () {
    late AppCoordinator coordinator;
    setUpAll(() => coordinator = AppCoordinator());

    test('its URL reads back with every filter, and without any', () async {
      for (final route in [
        LogsRoute(),
        LogsRoute.withQuery(
          const LogsQuery(
            text: 'quokka #error',
            levels: {'error', 'warning'},
            types: {'sync'},
            since: LogsSince.hour,
            order: LogsOrder.oldest,
            page: 2,
          ),
        ),
      ]) {
        final parsed = await coordinator.parseRouteFromUri(route.toUri());
        expect(parsed, isA<LogsRoute>());
        expect(parsed!.toUri(), route.toUri());
        expect((parsed as LogsRoute).logs, route.logs);
      }
      expect(LogsRoute().toUri().toString(), '/logs');
    });

    test('the queries are not its identity', () {
      expect(
        LogsRoute(queries: const {'q': 'a'}),
        LogsRoute(queries: const {'levels': 'error', 'page': '2'}),
      );
      expect(LogsRoute(queries: const {'q': 'a'}).props, isEmpty);
    });

    test('carries the sticky query into its URL', () {
      StickyQuery.configure({'device': 'B'});
      addTearDown(() => StickyQuery.configure(const {}));
      expect(LogsRoute(queries: const {'q': 'x'}).toUri().queryParameters, {
        'q': 'x',
        'device': 'B',
      });
    });

    test('setLogs writes through updateQueries: the notifier fires once, the '
        'URL syncs with a replace, the route on screen is not navigated to '
        'again', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = LogsRoute(queries: const {'q': 'a', 'device': 'B'});
      coordinator.active = route;
      var fired = 0;
      route.queryNotifier.addListener(() => fired++);

      route.setLogs(coordinator, route.logs.toggleLevel('error'));

      expect(fired, 1);
      expect(route.queries, {'q': 'a', 'levels': 'error', 'device': 'B'});
      expect(coordinator.rebuilds, [NavigationHistoryIntent.replace]);
      expect(coordinator.navigated, isEmpty);
    });

    test('a route that was left writes nothing', () {
      final coordinator = TestCoordinator();
      addTearDown(coordinator.dispose);
      final route = LogsRoute()..onDiscard();
      route.setLogs(coordinator, const LogsQuery(text: 'late'));
      expect(coordinator.rebuilds, isEmpty);
      expect(coordinator.navigated, isEmpty);
    });

    test('its page has a search field of its own: `/` focuses it', () {
      final route = LogsRoute();
      expect(route, isA<PageSearchField>());
      final focus = FocusNode();
      addTearDown(focus.dispose);
      route.attachField(focus);
      expect(() => route.focusSearch(), returnsNormally);
      route.detachField(focus);
    });
  });

  group('a line and the clear confirm are routes over the log', () {
    test('a line: /logs/:id, a sheet on the log\'s stack', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final route = LogEntrySheetRoute(
        id: '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
      );
      expect(
        route.toUri().toString(),
        '/logs/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
      );
      expect(route, isA<RouteSheet>());
      expect(route.parent, isA<LogsRoute>());
      expect(route.layout, LogsLayout);
      expect(route.props, [route.id]);
      expect(await coordinator.parseRouteFromUri(route.toUri()), route);
    });

    // QA 2026-09-28 #9: opened from a filtered log, the line's URL lost the
    // filters, and a refresh of it brought the log back unfiltered.
    test("a line keeps the log's queries: its URL says them, the log "
        'beneath it has them, and they are not its identity', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      const queries = {'levels': 'info', 'since': '1h'};
      final route = LogEntrySheetRoute(id: 'line-1', queries: queries);

      expect(route.toUri().path, '/logs/line-1');
      expect(route.toUri().queryParameters, queries);
      expect(route.parent, isA<LogsRoute>());
      expect((route.parent as LogsRoute).queries, queries);
      expect(route, LogEntrySheetRoute(id: 'line-1'));
      final parsed = await coordinator.parseRouteFromUri(route.toUri());
      expect(parsed, isA<LogEntrySheetRoute>());
      expect((parsed! as LogEntrySheetRoute).queries, queries);
      expect(parsed.toUri(), route.toUri());
    });

    // QA 2026-09-28 F5: /logs/clear dropped the log's filters, and a
    // refresh on it rebuilt an unfiltered log under the dialog.
    test("the confirm keeps the log's queries: its URL says them, the log "
        'beneath it has them', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      const queries = {'levels': 'warning', 'since': '1h'};
      final route = ClearLogsDialogRoute.over(LogsRoute(queries: queries));

      expect(route.toUri().path, '/logs/clear');
      expect(route.toUri().queryParameters, queries);
      expect((route.parent as LogsRoute).queries, queries);
      final parsed = await coordinator.parseRouteFromUri(route.toUri());
      expect((parsed! as ClearLogsDialogRoute).queries, queries);
      expect(parsed.toUri(), route.toUri());
    });

    test('the confirm: /logs/clear, a dialog on the log\'s stack', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final route = ClearLogsDialogRoute();
      expect(route.toUri().toString(), '/logs/clear');
      expect(route, isA<RouteDialog>());
      expect(route.parent, isA<LogsRoute>());
      expect(route.layout, LogsLayout);
      expect(
        await coordinator.parseRouteFromUri(Uri.parse('/logs/clear')),
        isA<ClearLogsDialogRoute>(),
      );
    });
  });
}
