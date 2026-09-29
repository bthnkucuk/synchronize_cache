import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/shell/views/part_failed_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/part_harness.dart';
import '../../helpers/test_app.dart';

/// The parts of the app the web build downloads on demand — the demo, the
/// log's page, the design gallery, the docs' renderer — seen from the site:
/// what a page downloads and what it does not, the stamp while a part is on
/// its way, the page that says a part did not arrive, and a native build,
/// which loads them all before its first frame.
///
/// Each test is a first visit ([firstVisit]): the parts are forgotten and
/// downloaded again through a loader the test watches.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  group('what a page downloads', () {
    testWidgets('the landing page downloads no part of the app: the demo, '
        'the log, the gallery and the docs\' renderer are never asked for', (
      tester,
    ) async {
      final loader = SpyLoader();
      firstVisit(loader);
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester);

      expect(app.coordinator.activePath.activeRoute, isA<LandingRoute>());
      verifyNever(() => loader.load(any()));
      for (final part in everyPart) {
        expect(part.state, isA<PartIdle>(), reason: part.label);
      }
      expect(app.coordinator.module.demo.started, isFalse);

      // The site's own sections do not either.
      await app.site.openSection(AppSection.docs);
      await app.settle(tester);
      expect(app.coordinator.activePath.activeRoute, isA<DocsIndexRoute>());
      verifyNever(() => loader.load(any()));

      await app.close(tester);
    });

    testWidgets('the first page of the docs downloads the renderer, and '
        'nothing else; the next page finds it there', (tester) async {
      final loader = SpyLoader();
      firstVisit(loader);
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/docs/testing');

      verify(() => loader.load(DocsPageView.renderer)).called(1);
      verifyNoMoreInteractions(loader);
      expect(find.byType(DocArticle), findsOneWidget);

      await app.coordinator.navigate(DocsPageRoute(slug: 'quick-start'));
      await app.settle(tester);
      expect(find.byType(DocArticle), findsOneWidget);
      verifyNoMoreInteractions(loader);

      await app.close(tester);
    });

    testWidgets('a renderer that does not arrive: the page says so, and '
        '"Try again" shows it', (tester) async {
      firstVisit(const FailingLoader());
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/docs/testing');

      expect(find.byType(DocArticle), findsNothing);
      expect(
        find.text('The docs renderer could not be downloaded.'),
        findsOneWidget,
      );

      DeferredPart.loader = const PartLoader();
      await tester.tap(find.text('Try again'));
      await app.settle(tester);
      expect(find.byType(DocArticle), findsOneWidget);
      expect(app.location.path, '/docs/testing');

      await app.close(tester);
    });
  });

  group('on its way', () {
    testWidgets('while a part downloads, the design\'s loading stamp says '
        'so over the page the reader is leaving; it goes when the part is '
        'there, and never shows again', (tester) async {
      final gate = Completer<void>();
      firstVisit(GatedLoader(gate.future));
      final app = TestApp(bundle: bundle);
      await app.pump(tester);

      unawaited(app.site.openSection(AppSection.logs));
      await tester.pump();
      await tester.pump();
      // A download is a transient state: the stamp waits the design's
      // delay — a part the browser has cached comes within it.
      expect(find.textContaining('LOADING'), findsNothing);
      await tester.pump(AppMotion.pendingDelay);
      expect(find.text("LOADING THE LOG'S PAGE"), findsOneWidget);
      expect(app.coordinator.activePath.activeRoute, isA<LandingRoute>());

      gate.complete();
      await app.settle(tester);
      expect(find.text("LOADING THE LOG'S PAGE"), findsNothing);
      expect(app.coordinator.activePath.activeRoute, isA<LogsRoute>());

      await app.site.openSection(AppSection.home);
      await app.settle(tester);
      unawaited(app.site.openSection(AppSection.logs));
      await tester.pump();
      expect(find.textContaining('LOADING'), findsNothing);
      await app.settle(tester);

      await app.close(tester);
    });

    testWidgets('a part that arrives within the design\'s delay — from the '
        "browser's cache — shows no stamp at any frame", (tester) async {
      final gate = Completer<void>();
      firstVisit(GatedLoader(gate.future));
      final app = TestApp(bundle: bundle);
      await app.pump(tester);

      unawaited(app.site.openSection(AppSection.logs));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.textContaining('LOADING'), findsNothing);
      }
      gate.complete();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(find.textContaining('LOADING'), findsNothing);
      }
      expect(app.coordinator.activePath.activeRoute, isA<LogsRoute>());

      await app.close(tester);
    });
  });

  group('a part that does not arrive', () {
    testWidgets('opened at its URL, the page says so in its section, at that '
        'URL; "Try again" opens the page in its place', (tester) async {
      firstVisit(const FailingLoader());
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');

      expect(tester.takeException(), isNull);
      expect(app.location.path, '/app/todos');
      expect(app.site.section, AppSection.demo);
      expect(app.coordinator.module.demoPath.stack, [isA<PartFailedRoute>()]);
      expect(find.text('The demo could not be downloaded.'), findsOneWidget);

      // Still offline: the page stays.
      await tester.tap(find.text('Try again'));
      await app.settle(tester);
      expect(app.coordinator.module.demoPath.stack, [isA<PartFailedRoute>()]);

      DeferredPart.loader = const PartLoader();
      await tester.tap(find.text('Try again'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
      expect(app.coordinator.module.demoTabs.activeRoute, TodosTab());
      expect(find.byType(PartFailedView), findsNothing);

      await app.close(tester);
    });

    testWidgets('opened from the site — the demo\'s section — the page says '
        'so at the first tab\'s URL, whose binding made it; the section '
        'opened again tries again', (tester) async {
      firstVisit(const FailingLoader());
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester);

      await TestApp.drive(tester, app.site.openLink(DemoIndexRoute()));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(app.site.section, AppSection.demo);
      expect(find.text('The demo could not be downloaded.'), findsOneWidget);

      // Away and back, still offline: the page is shown again.
      await TestApp.drive(tester, app.site.openSection(AppSection.home));
      await app.settle(tester);
      await TestApp.drive(tester, app.site.openSection(AppSection.demo));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(app.coordinator.module.demoPath.stack, [isA<PartFailedRoute>()]);

      DeferredPart.loader = const PartLoader();
      await TestApp.drive(tester, app.site.openSection(AppSection.home));
      await app.settle(tester);
      await TestApp.drive(tester, app.site.openSection(AppSection.demo));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
      expect(app.coordinator.module.demoTabs.activeRoute, TodosTab());

      await app.close(tester);
    });
  });

  group('the binding table', () {
    test('every route of a part is bound deferred, and has its own test', () {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final parts = coordinator.module.routeParts;
      expect(parts.keys.toSet(), {
        ...demoPartRoutes.keys,
        ...logsPartRoutes.keys,
        ...designPartRoutes.keys,
      });
      for (final id in demoPartRoutes.keys) {
        expect(parts[id], same(AppRouteModule.demoPart), reason: '$id');
      }
      for (final id in logsPartRoutes.keys) {
        expect(parts[id], same(AppRouteModule.logsPart), reason: '$id');
      }
      for (final id in designPartRoutes.keys) {
        expect(parts[id], same(AppRouteModule.designPart), reason: '$id');
      }
    });

    test('a route of a part is made at once — what restoration asks for — '
        'only once its part is there', () {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final module = coordinator.module;
      final todos = appLocation(DemoRouteId.todos);
      final landing = appLocation(HomeRouteId.landing);
      expect(module.routeNow(todos), TodosTab());
      expect(module.routeNow(landing), LandingRoute());

      AppRouteModule.demoPart.debugForget();
      addTearDown(AppRouteModule.demoPart.debugRestore);
      expect(module.routeNow(todos), isNull);
      expect(module.routeNow(landing), LandingRoute());
    });
  });

  group('a native build', () {
    testWidgets('loads every part before its first frame, and starts the '
        'demo', (tester) async {
      final loader = SpyLoader();
      firstVisit(loader);
      final coordinator = AppCoordinator();
      DI.registerSingleton<AppCoordinator>(coordinator);
      addTearDown(() async {
        await DI.unregister<AppCoordinator>();
        coordinator.dispose();
      });

      await TestApp.drive(tester, loadEveryPart());

      for (final part in everyPart) {
        expect(part.isLoaded, isTrue, reason: part.label);
        verify(() => loader.load(part)).called(1);
      }
      expect(coordinator.module.demo.started, isTrue);
      expect(coordinator.module.demoTabs.pinned, hasLength(6));
    });
  });
}
