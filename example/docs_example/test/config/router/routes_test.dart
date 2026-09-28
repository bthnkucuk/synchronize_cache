import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/design/views/design_discard_dialog_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Every URL of the app: the manifest matches it, the binding builds the
/// route it names, and the route writes the same URL back — and opened as
/// the page's URL (a link from outside, or a refresh), the app shows it.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  group('the manifest', () {
    test('is composed of one fragment per feature, and validates', () {
      final manifest = AppRouteModule.manifest;
      expect(manifest.routes, hasLength(28));
      expect(manifest.layouts, hasLength(6));
      // The composed codec scopes each id by its fragment: the graph goes
      // through JSON and comes back the same.
      final decoded = RouteManifest<RouteId>.decode(
        manifest.encode(),
        idCodec: manifest.idCodec,
      );
      expect(
        decoded.routes.map((r) => r.path),
        manifest.routes.map((r) => r.path),
      );
    });

    test('the demo tab shell is an indexed layout of the five tabs', () {
      final shell = AppRouteModule.manifest[DemoRouteId.tabs]!;
      expect(shell, isA<RouteManifestLayout<RouteId>>());
      final kind = (shell as RouteManifestLayout<RouteId>).kind;
      expect(kind, isA<RouteManifestIndexedKind<RouteId>>());
      expect(kind.childIds, demoTabIds);
      final sections = AppRouteModule.manifest[ShellRouteId.shell]!;
      expect((sections as RouteManifestLayout<RouteId>).kind.childIds, [
        HomeRouteId.layout,
        DocsRouteId.layout,
        DemoRouteId.layout,
        LogsRouteId.layout,
      ]);
    });
  });

  group('every URL resolves to its route and back', () {
    // A coordinator parses without being on screen; its services are only
    // read by guards, which parsing does not run.
    late AppCoordinator coordinator;
    setUpAll(() {
      coordinator = AppCoordinator();
    });

    final cases = <String, Matcher>{
      '/': isA<LandingRoute>(),
      '/design': isA<DesignRoute>(),
      '/design/sheet': isA<DesignSheetRoute>(),
      '/design/sort': isA<DesignSortSheetRoute>(),
      '/design/discard': isA<DesignDiscardDialogRoute>(),
      '/docs': isA<DocsIndexRoute>(),
      '/docs/sync-engine': isA<DocsPageRoute>()
          .having((r) => r.slug, 'slug', 'sync-engine')
          .having((r) => r.anchor.value, 'anchor', isNull),
      '/docs/sync-engine#users': isA<DocsPageRoute>().having(
        (r) => r.anchor.value?.id,
        'anchor',
        'users',
      ),
      '/docs/quick-start/contents': isA<DocsContentsSheetRoute>().having(
        (r) => r.slug,
        'slug',
        'quick-start',
      ),
      '/search?q=cursor&sort=recency': isA<SearchRoute>()
          .having((r) => r.search.text, 'text', 'cursor')
          .having((r) => r.search.sort, 'sort', SearchSort.recency),
      '/app': isA<DemoIndexRoute>(),
      '/app/sign-in?next=%2Fapp%2Fnotes': isA<SignInRoute>().having(
        (r) => r.next,
        'next',
        '/app/notes',
      ),
      '/app/todos': isA<TodosTab>(),
      '/app/todos/42': isA<TodoDetailRoute>().having((r) => r.id, 'id', '42'),
      '/app/notes': isA<NotesTab>(),
      '/app/notes/7': isA<NoteDetailRoute>().having((r) => r.id, 'id', '7'),
      '/app/search': isA<SearchTab>(),
      '/app/lab': isA<LabTab>(),
      '/app/lab/sync': isA<SyncLabRoute>(),
      '/app/lab/search': isA<SearchLabRoute>(),
      '/app/lab/users': isA<UsersLabRoute>(),
      '/app/sync-log': isA<SyncLogTab>(),
      '/logs': isA<LogsRoute>(),
      '/logs?q=cursor&levels=error+warning&types=sync&since=1h&order=oldest&page=2':
          isA<LogsRoute>()
              .having((r) => r.logs.text, 'text', 'cursor')
              .having((r) => r.logs.levels, 'levels', {'error', 'warning'})
              .having((r) => r.logs.page, 'page', 2),
      '/logs/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b': isA<LogEntrySheetRoute>()
          .having((r) => r.id, 'id', '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b'),
      '/logs/clear': isA<ClearLogsDialogRoute>(),
      '/logs/filters': isA<LogsFiltersSheetRoute>(),
      '/logs/filters?levels=error+warning&since=1h&order=oldest':
          isA<LogsFiltersSheetRoute>()
              .having((r) => r.logs.levels, 'levels', {'error', 'warning'})
              .having((r) => r.logs.since, 'since', LogsSince.hour)
              .having((r) => r.logs.order, 'order', LogsOrder.oldest),
      '/no/such/page': isA<NotFoundRoute>(),
    };
    for (final MapEntry(key: url, value: matcher) in cases.entries) {
      test(url, () async {
        final route = await coordinator.parseRouteFromUri(Uri.parse(url));
        expect(route, matcher);
        expect(route!.toUri(), Uri.parse(url));
      });
    }

    test('the old address of the docs search builds the search palette, '
        'which writes its own address back', () async {
      final route = await coordinator.parseRouteFromUri(
        Uri.parse('/docs/search?q=cursor&sort=recency'),
      );
      expect(
        route,
        isA<SearchRoute>().having((r) => r.search.text, 'text', 'cursor'),
      );
      expect(route!.toUri(), Uri.parse('/search?q=cursor&sort=recency'));
    });

    test('a sticky ?device= is carried by every route it builds', () async {
      StickyQuery.configure({'device': 'B'});
      addTearDown(() => StickyQuery.configure(const {}));
      final route = await coordinator.parseRouteFromUri(
        Uri.parse('/docs/search?q=cursor&device=B'),
      );
      expect(route!.toUri().queryParameters, {'q': 'cursor', 'device': 'B'});
      expect(
        TodoDetailRoute(id: '1').toUri().toString(),
        '/app/todos/1?device=B',
      );
      expect(
        DocsPageRoute(slug: 'migration', anchor: 'outbox-indexes-021').toUri(),
        Uri.parse('/docs/migration?device=B#outbox-indexes-021'),
      );
    });
  });

  group('opened at its URL — a link, or a refresh — the app shows it', () {
    final pages = <String, (String, Type)>{
      '/': ('/', LandingRoute),
      '/design': ('/design', DesignRoute),
      '/design/sheet': ('/design/sheet', DesignSheetRoute),
      '/design/discard': ('/design/discard', DesignDiscardDialogRoute),
      '/docs': ('/docs', DocsIndexRoute),
      '/docs/testing': ('/docs/testing', DocsPageRoute),
      '/docs/testing/contents': (
        '/docs/testing/contents',
        DocsContentsSheetRoute,
      ),
      '/search?q=cursor': ('/search?q=cursor', SearchRoute),
      '/docs/search?q=cursor': ('/search?q=cursor', SearchRoute),
      '/app/todos': ('/app/todos', TodosTab),
      '/app/lab/users': ('/app/lab/users', UsersLabRoute),
      '/logs': ('/logs', LogsRoute),
      '/logs/filters?levels=error': (
        '/logs/filters?levels=error',
        LogsFiltersSheetRoute,
      ),
      '/nowhere': ('/nowhere', NotFoundRoute),
    };
    for (final MapEntry(key: url, value: (expected, type)) in pages.entries) {
      testWidgets(url, (tester) async {
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: url);

        expect(app.location.toString(), expected);
        expect(app.coordinator.activePath.activeRoute.runtimeType, type);

        await app.close(tester);
      });
    }

    testWidgets('a refresh with a query string keeps it, and the next page '
        'keeps ?device=', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(
        tester,
        location: '/docs/search?q=cursor&sort=recency&device=B',
      );

      final search = app.coordinator.activePath.activeRoute! as SearchRoute;
      expect(search.search.text, 'cursor');
      expect(search.search.sort, SearchSort.recency);
      expect(app.location.queryParameters, {
        'q': 'cursor',
        'sort': 'recency',
        'device': 'B',
      });

      await app.coordinator.navigate(DocsPageRoute(slug: 'quick-start'));
      await app.settle(tester);
      expect(app.location.toString(), '/docs/quick-start?device=B');

      await app.close(tester);
    });

    testWidgets('a link opens what its URL opens; a route without a deep '
        'link of its own is navigated to, and the other sections keep '
        'their stacks', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos/42');
      await TestApp.drive(
        tester,
        app.coordinator.openLink(DocsPageRoute(slug: 'sync-engine')),
      );
      await app.settle(tester);
      expect(app.location.path, '/docs/sync-engine');

      await TestApp.drive(tester, app.coordinator.openLink(LogsRoute()));
      await app.settle(tester);
      expect(app.location.path, '/logs');
      expect(app.coordinator.module.docsPath.stack, [
        DocsPageRoute(slug: 'sync-engine'),
      ]);
      expect(app.coordinator.module.demoPath.stack, [
        isA<DemoTabsLayout>(),
        TodoDetailRoute(id: '42'),
      ]);
      expect(
        app.coordinator.lastNavigationCommit!.historyIntent,
        NavigationHistoryIntent.push,
      );

      await app.close(tester);
    });

    testWidgets('the section a URL belongs to is the one selected', (
      tester,
    ) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/logs');
      expect(app.coordinator.section, AppSection.logs);

      await app.coordinator.openSection(AppSection.docs);
      await app.settle(tester);
      expect(app.coordinator.section, AppSection.docs);
      expect(app.location.path, '/docs');

      await app.close(tester);
    });
  });
}
