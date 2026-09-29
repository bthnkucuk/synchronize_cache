import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/views/part_failed_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';

/// What every route says of itself ([RouteSeo]): one URL of each route of
/// the manifest, made into its route the way the router makes it — every
/// page has a title and a description, and no sheet or dialog has one (it
/// lies over a page, whose title stays).
void main() {
  late DocsTestBundle bundle;
  late DocsLibrary docs;
  late AppCoordinator coordinator;

  setUpAll(() async {
    bundle = DocsTestBundle.load();
    docs = DocsLibrary(AssetDocsSource(bundle: bundle));
    DI.registerSingleton<DocsLibrary>(docs);
    await docs.manifest();
    // Parsing needs no services: only guards read them, and parsing runs
    // none.
    coordinator = AppCoordinator();
  });
  tearDownAll(() => DI.unregister<DocsLibrary>());

  /// One URL of each route of the manifest.
  const urls = <RouteId, String>{
    HomeRouteId.landing: '/',
    DesignRouteId.gallery: '/design',
    DesignRouteId.sheet: '/design/sheet',
    DesignRouteId.sort: '/design/sort',
    DesignRouteId.discard: '/design/discard',
    DocsRouteId.overview: '/docs',
    DocsRouteId.page: '/docs/sync-engine#users',
    DocsRouteId.contents: '/docs/quick-start/contents',
    SearchRouteId.search: '/search?q=cursor&sort=recency',
    SearchRouteId.docsSearch: '/docs/search?q=cursor',
    DemoRouteId.root: '/app',
    DemoRouteId.signIn: '/app/sign-in?next=%2Fapp%2Fnotes',
    DemoRouteId.user: '/app/user',
    DemoRouteId.anotherUser: '/app/users/new',
    DemoRouteId.forgetUser: '/app/users/alice/forget',
    DemoRouteId.todos: '/app/todos',
    DemoRouteId.todo: '/app/todos/42',
    DemoRouteId.todoNew: '/app/todos/new',
    DemoRouteId.todoEdit: '/app/todos/42/edit',
    DemoRouteId.todoConflict: '/app/todos/42/conflict',
    DemoRouteId.todoSync: '/app/todos/42/sync',
    DemoRouteId.todoDelete: '/app/todos/42/delete',
    DemoRouteId.todoClose: '/app/todos/42/close',
    DemoRouteId.syncPanel: '/app/sync',
    DemoRouteId.syncDiscard: '/app/sync/discard',
    DemoRouteId.notes: '/app/notes',
    DemoRouteId.note: '/app/notes/7',
    DemoRouteId.noteNew: '/app/notes/new',
    DemoRouteId.noteEdit: '/app/notes/7/edit',
    DemoRouteId.noteDelete: '/app/notes/7/delete',
    DemoRouteId.noteSync: '/app/notes/7/sync',
    DemoRouteId.noteClose: '/app/notes/7/close',
    DemoRouteId.search: '/app/search?q=sunucu&kinds=todos,messages',
    DemoRouteId.searchItem: '/app/search/items/quotes/q1',
    DemoRouteId.lab: '/app/lab',
    DemoRouteId.syncLab: '/app/lab/sync',
    DemoRouteId.searchLab: '/app/lab/search',
    DemoRouteId.labNewItem: '/app/lab/search/new',
    DemoRouteId.usersLab: '/app/lab/users',
    DemoRouteId.casesLab: '/app/lab/cases',
    DemoRouteId.casePreferences: '/app/lab/cases/preferences',
    DemoRouteId.devices: '/app/devices',
    DemoRouteId.newItem: '/app/new',
    DemoRouteId.lookInside: '/app/inside',
    DemoRouteId.deviceClose: '/app/devices/B/close',
    DemoRouteId.syncLog: '/app/sync-log',
    DemoRouteId.tables: '/app/tables?table=tags',
    DemoRouteId.tablesPurge: '/app/tables/purge',
    DemoRouteId.syncLabReset: '/app/lab/sync/reset',
    DemoRouteId.searchLabReset: '/app/lab/search/reset',
    DemoRouteId.usersLabReset: '/app/lab/users/reset',
    DemoRouteId.tablesReset: '/app/tables/reset',
    DemoRouteId.syncRun: '/app/sync-log/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
    LogsRouteId.logs: '/logs?q=cursor&levels=error',
    LogsRouteId.entry: '/logs/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
    LogsRouteId.clear: '/logs/clear',
    LogsRouteId.filters: '/logs/filters',
    LogsRouteId.download: '/logs/download',
  };

  Future<AppRoute> routeAt(String url) async =>
      (await coordinator.parseRouteFromUri(Uri.parse(url)))!;

  bool liesOver(AppRoute route) => route is RouteSheet || route is RouteDialog;

  test('every route of the manifest has a URL here', () {
    expect(urls.keys.toSet(), {
      for (final route in AppRouteModule.manifest.routes) route.id,
    });
  });

  group('every page has a title and a description; no sheet or dialog has '
      'one', () {
    for (final MapEntry(key: id, value: url) in urls.entries) {
      test('$id: $url', () async {
        final route = await routeAt(url);
        if (liesOver(route)) {
          expect(route, isNot(isA<RouteSeo>()));
          return;
        }
        expect(route, isA<RouteSeo>());
        final seo = (route as RouteSeo).seo;
        expect(seo.title, isNotEmpty);
        expect(seo.title, contains(Site.name));
        if (route is! LandingRoute) {
          expect(seo.title, endsWith(' · ${Site.name}'));
        }
        expect(seo.description, isNotEmpty);
        expect(seo.description.length, lessThanOrEqualTo(maxDescriptionLength));
        expect(seo.description, isNot(contains('  ')));
      });
    }
  });

  test('the table: each page, what its tab and its head say', () async {
    final rows = <String>[];
    for (final url in urls.values) {
      final route = await routeAt(url);
      if (route is! RouteSeo) continue;
      final seo = route.seo;
      rows.add(
        '$url | ${seo.title} | ${seo.description} | '
        '${seo.robots ?? '-'} | ${seo.canonical ?? '-'}',
      );
    }
    for (final entry in (await docs.manifest()).pages) {
      final seo = DocsPageRoute(slug: entry.slug).seo;
      rows.add('/docs/${entry.slug} | ${seo.title} | ${seo.description}');
    }
    // ignore: avoid_print — the table the report shows.
    print('Titles and descriptions:\n  ${rows.join('\n  ')}');
    expect(rows, hasLength(greaterThan(20)));
  });

  group('what the pages say', () {
    Future<SeoMeta> seoAt(String url) async =>
        ((await routeAt(url)) as RouteSeo).seo;

    test("the landing page: the site's name and what it is, the title "
        '`web/index.html` has', () async {
      final seo = await seoAt('/');
      expect(
        seo.title,
        'offline_first_sync_drift — offline-first sync for Dart & Flutter',
      );
      expect(seo.description, Site.description);
      expect(seo.canonical, Uri(path: '/'));
      expect(seo.robots, isNull);
      expect(seo.type, 'website');
    });

    test("the docs' index", () async {
      final seo = await seoAt('/docs');
      expect(seo.title, 'Documentation · offline_first_sync_drift');
      expect(seo.description, DocsIndexRoute.summary);
      expect(seo.canonical, Uri(path: '/docs'));
    });

    test("a page of the docs: the manifest's title and description, an "
        'article, listed under its path without the anchor', () async {
      final seo = await seoAt('/docs/sync-engine#users');
      expect(
        seo.title,
        'SyncEngine: Lifecycle and Services · offline_first_sync_drift',
      );
      expect(
        seo.description,
        'SyncEngine is the central class of the library that orchestrates '
        'the entire synchronization process between a local database '
        '(Drift) and a remote server.',
      );
      expect(seo.type, 'article');
      expect(seo.canonical, Uri(path: '/docs/sync-engine'));
      expect(seo.robots, isNull);
    });

    test('every page of the docs says what its manifest entry says', () async {
      for (final entry in (await docs.manifest()).pages) {
        final seo = DocsPageRoute(slug: entry.slug).seo;
        expect(seo.title, '${entry.title} · ${Site.name}');
        expect(seo.description, entry.description);
        expect(seo.description, isNotEmpty, reason: entry.slug);
      }
    });

    test('a page the docs do not have is not found, and not listed', () async {
      final seo = await seoAt('/docs/no-such-page');
      expect(seo.title, 'Page not found · offline_first_sync_drift');
      expect(seo.description, contains('"no-such-page"'));
      expect(seo.robots, 'noindex');
      expect(seo.canonical, isNull);
    });

    test('a search: what is searched for, and how it is ordered; never '
        'listed', () async {
      expect(
        (await seoAt('/search')).title,
        'Search · offline_first_sync_drift',
      );
      expect(
        (await seoAt('/search?q=cursor')).title,
        'Search: cursor · offline_first_sync_drift',
      );
      final seo = await seoAt('/search?q=cursor&sort=recency');
      expect(
        seo.title,
        'Search: cursor (newest first) · offline_first_sync_drift',
      );
      expect(
        seo.description,
        'Pages of the documentation of offline_first_sync_drift that match '
        '"cursor" (newest first).',
      );
      expect(seo.robots, 'noindex');
      expect(seo.canonical, isNull);
      // The old address of the docs' search is the same palette.
      expect(
        (await seoAt('/docs/search?q=cursor')).title,
        'Search: cursor · offline_first_sync_drift',
      );
    });

    test('a long search is cut in the title', () async {
      final seo = await seoAt('/search?q=${'offline ' * 20}');
      expect(seo.title, startsWith('Search: offline offline'));
      expect(seo.title, contains('… · '));
      expect(seo.title.length, lessThan(100));
    });

    test('a URL nobody knows is not found, and not listed', () async {
      final seo = await seoAt('/no/such/page');
      expect(seo.title, 'Page not found · offline_first_sync_drift');
      expect(seo.description, startsWith('Nothing lives at /no/such/page'));
      expect(seo.robots, 'noindex');
      expect(seo.canonical, isNull);
    });

    test('a part of the app that did not arrive: said so, not listed', () {
      final seo = PartFailedRoute(
        uri: Uri.parse('/app/todos'),
        failure: PartLoadFailure(AppRouteModule.demoPart, 'offline'),
        layout: DemoLayout,
      ).seo;
      expect(seo.title, 'Download failed · offline_first_sync_drift');
      expect(seo.description, startsWith('The demo could not be downloaded.'));
      expect(seo.robots, 'noindex');
      expect(seo.canonical, isNull);
    });

    test("the demo's pages are the demo's: `<page> · Demo`", () async {
      final titles = {
        for (final url in [
          '/app/sign-in?next=%2Fapp%2Fnotes',
          '/app/todos',
          '/app/notes',
          '/app/search',
          '/app/search?q=sunucu',
          '/app/lab',
          '/app/sync-log',
          '/app/todos/42',
          '/app/notes/7',
          '/app/lab/sync',
          '/app/lab/search',
          '/app/lab/users',
          '/app/lab/cases',
        ])
          url: (await seoAt(url)).title.replaceAll(' · ${Site.name}', ''),
      };
      expect(titles, {
        '/app/sign-in?next=%2Fapp%2Fnotes': 'Sign in · Demo',
        '/app/todos': 'Todos · Demo',
        '/app/notes': 'Notes · Demo',
        '/app/search': 'Search · Demo',
        '/app/search?q=sunucu': 'Search: sunucu · Demo',
        '/app/lab': 'Lab · Demo',
        '/app/sync-log': 'Sync log · Demo',
        '/app/todos/42': 'Todo · Demo',
        '/app/notes/7': 'Note · Demo',
        '/app/lab/sync': 'Sync scenarios · Demo',
        '/app/lab/search': 'Search lab · Demo',
        '/app/lab/users': 'Users lab · Demo',
        '/app/lab/cases': 'Cases · Demo',
      });
    });

    test('the log and the design gallery', () async {
      final log = await seoAt('/logs?q=cursor&levels=error');
      expect(log.title, 'Log · offline_first_sync_drift');
      // Listed under its path: the query is what is shown, not the page.
      expect(log.canonical, Uri(path: '/logs'));
      final design = await seoAt('/design');
      expect(design.title, 'Design system · offline_first_sync_drift');
      expect(design.description, startsWith('Hard Copy'));
    });

    test('a sticky ?device= is never part of the canonical URL', () async {
      final seo = await seoAt('/docs/testing?device=B');
      expect(seo.canonical, Uri(path: '/docs/testing'));
    });
  });

  group('re-titled while on screen', () {
    test("a search's query typed into, or merged by zenrouter's onUpdate, "
        'says so: the title follows', () {
      final route = SearchRoute.withSearch(
        const DocsSearchQuery(text: 'cursor'),
      );
      addTearDown(route.onDiscard);
      final updates = route.seoUpdates!;
      var told = 0;
      updates.addListener(() => told++);

      route.queries = {'q': 'outbox'};
      expect(told, 1);
      expect(route.seo.title, 'Search: outbox · offline_first_sync_drift');

      route.onUpdate(SearchRoute(queries: const {'q': 'drift'}));
      expect(told, 2);
      expect(route.seo.title, 'Search: drift · offline_first_sync_drift');
    });

    test('a page of the docs opened before the list of pages was read '
        'reads as the documentation, asks for the list, and is re-titled '
        'when it arrives', () async {
      final fresh = DocsLibrary(AssetDocsSource(bundle: bundle));
      DI.registerSingleton<DocsLibrary>(fresh);
      addTearDown(() => DI.registerSingleton<DocsLibrary>(docs));

      final route = DocsPageRoute(slug: 'quick-start');
      expect(route.seo.title, 'Documentation · offline_first_sync_drift');
      expect(route.seo.description, DocsIndexRoute.summary);
      expect(route.seo.robots, isNull);

      final arrived = Completer<void>();
      route.seoUpdates.addListener(arrived.complete);
      await arrived.future;
      expect(route.seo.title, 'Quick Start · offline_first_sync_drift');
      expect(route.seo.description, startsWith('Install offline_first_sync'));
    });
  });
}
