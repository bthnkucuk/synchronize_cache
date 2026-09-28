import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `/logs/filters` on its own — a sheet route over the log that edits the
/// log's own queries (ire's sheet → parent): its URL carries them and reads
/// back, a pick is written through the log beneath and into the sheet's URL
/// in place, and opened from its URL it brings the log with those filters.
void main() {
  const filtered = LogsQuery(
    text: 'quokka',
    levels: {'error', 'warning'},
    types: {'sync'},
    since: LogsSince.hour,
    order: LogsOrder.oldest,
  );

  test('is a sheet over the log, on the log\'s stack; opened from its URL '
      'it brings the log with the same queries', () {
    final sheet = LogsFiltersSheetRoute(
      queries: filtered.applyToQueries(const {}),
    );
    expect(sheet, isA<RouteSheet>());
    expect(sheet, isA<RouteQueryParameters>());
    expect(sheet.deeplinkStrategy, DeeplinkStrategy.custom);
    expect(sheet.layout, LogsLayout);
    expect(sheet.parent, isA<LogsRoute>());
    expect((sheet.parent as LogsRoute).logs, filtered);
    expect(sheet.logs, filtered);
  });

  test('pushed from the log, it starts from the log\'s queries', () {
    final page = LogsRoute.withQuery(filtered);
    expect(LogsFiltersSheetRoute.over(page).queries, page.queries);
  });

  test('its URL is /logs/filters with the log\'s queries, and reads back — '
      'a line of the log is still a line', () async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    for (final sheet in [
      LogsFiltersSheetRoute(),
      LogsFiltersSheetRoute.over(LogsRoute.withQuery(filtered)),
    ]) {
      final parsed = await coordinator.parseRouteFromUri(sheet.toUri());
      expect(parsed, isA<LogsFiltersSheetRoute>());
      expect(parsed!.toUri(), sheet.toUri());
      expect((parsed as LogsFiltersSheetRoute).logs, sheet.logs);
    }
    expect(LogsFiltersSheetRoute().toUri().toString(), '/logs/filters');
    expect(
      LogsFiltersSheetRoute(queries: const {'levels': 'error'}).toUri(),
      Uri.parse('/logs/filters?levels=error'),
    );
    expect(
      await coordinator.parseRouteFromUri(
        Uri.parse('/logs/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b'),
      ),
      isA<LogEntrySheetRoute>(),
    );
  });

  test('the app\'s manifest hangs /logs/filters from the log\'s layout, and '
      'ranks it above /logs/:id — two literal segments against one — so '
      'neither takes the other\'s URLs', () async {
    final graph = AppRouteModule.manifest;
    expect(graph[LogsRouteId.filters]?.parentId, LogsRouteId.layout);
    expect(graph.match(Uri.parse('/logs/filters'))?.id, LogsRouteId.filters);
    expect(graph.match(Uri.parse('/logs/abc'))?.id, LogsRouteId.entry);
    expect(graph.match(Uri.parse('/logs/clear'))?.id, LogsRouteId.clear);

    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    expect(
      await coordinator.parseRouteFromUri(Uri.parse('/logs/filters')),
      isA<LogsFiltersSheetRoute>(),
    );
    expect(
      await coordinator.parseRouteFromUri(Uri.parse('/logs/abc')),
      isA<LogEntrySheetRoute>().having((r) => r.id, 'id', 'abc'),
    );
    expect(const AppLocations().logsFilters(), Uri.parse('/logs/filters'));
  });

  test('carries the sticky query into its URL', () {
    StickyQuery.configure({'device': 'B'});
    addTearDown(() => StickyQuery.configure(const {}));
    expect(
      LogsFiltersSheetRoute(queries: const {'since': '5m'})
          .toUri()
          .queryParameters,
      {'since': '5m', 'device': 'B'},
    );
  });

  test('the queries are not its identity', () {
    expect(
      LogsFiltersSheetRoute(queries: const {'levels': 'error'}),
      LogsFiltersSheetRoute(queries: const {'order': 'oldest'}),
    );
    expect(LogsFiltersSheetRoute().props, isEmpty);
  });

  testWidgets('is presented as the design\'s sheet page, named for the '
      'log', (tester) async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    final sheet = LogsFiltersSheetRoute();
    late Page<void> page;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          page = sheet
              .transition<LogsFiltersSheetRoute>(coordinator)
              .pageBuilder(context, ValueKey(sheet), const SizedBox());
          return const SizedBox();
        },
      ),
    );
    expect(page, isA<AppSheetPage<void>>());
    expect(page.name, 'LogsFiltersSheet');
  });

  test('closed, it leaves the log\'s URL in place of its own: the history '
      'entry is replaced', () {
    final coordinator = TestCoordinator();
    addTearDown(coordinator.dispose);
    LogsFiltersSheetRoute().onDidPop(null, coordinator);
    expect(coordinator.consumeHistoryIntent(), NavigationHistoryIntent.replace);
  });

  group('a pick', () {
    late TestCoordinator coordinator;
    late NavigationPath<AppRoute> path;
    setUp(() {
      coordinator = TestCoordinator();
      path = NavigationPath<AppRoute>.createWith(
        coordinator: coordinator,
        label: 'logs',
      );
    });
    tearDown(() => coordinator.dispose());

    test('is written through the log beneath — its list follows at once — '
        'and into the sheet\'s URL in place; nothing is navigated', () async {
      final page = LogsRoute(queries: const {'q': 'quokka', 'device': 'B'});
      final sheet = LogsFiltersSheetRoute.over(page);
      await path.pushSilently(page);
      await path.pushSilently(sheet);
      coordinator.active = sheet;
      var fired = 0;
      page.queryNotifier.addListener(() => fired++);

      sheet.setLogs(coordinator, sheet.logs.toggleLevel('error'));

      expect(fired, 1);
      expect(page.queries, {'q': 'quokka', 'levels': 'error', 'device': 'B'});
      expect(sheet.queries, page.queries);
      expect(coordinator.rebuilds, [NavigationHistoryIntent.replace]);
      expect(coordinator.navigated, isEmpty);
    });

    test('from a sheet on its way out writes nothing', () async {
      final page = LogsRoute();
      final sheet = LogsFiltersSheetRoute.over(page);
      await path.pushSilently(page);
      await path.pushSilently(sheet);
      sheet.onDiscard();

      sheet.setLogs(coordinator, const LogsQuery(since: LogsSince.hour));

      expect(page.queries, isEmpty);
      expect(coordinator.rebuilds, isEmpty);
      expect(coordinator.navigated, isEmpty);
    });
  });

  test('the filter button counts the filters that are not the defaults — '
      'the levels, how far back, the order; the search and the types are '
      'the page\'s own', () {
    expect(LogsFiltersSheetRoute.changed(const LogsQuery()), 0);
    expect(
      LogsFiltersSheetRoute.changed(
        const LogsQuery(text: 'x', types: {'sync'}, page: 3),
      ),
      0,
    );
    expect(LogsFiltersSheetRoute.changed(filtered), 3);
    expect(
      LogsFiltersSheetRoute.changed(const LogsQuery(levels: {'error'})),
      1,
    );
    expect(
      LogsFiltersSheetRoute.reset(filtered),
      const LogsQuery(text: 'quokka', types: {'sync'}),
    );
  });
}
