import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_discard_dialog_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_coordinator.dart';

/// `/design`'s sheets and dialog are routes with paths of their own —
/// `/design/sheet`, `/design/sort`, `/design/discard` — pushed over the
/// gallery, which stays the page beneath them however they were opened.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  final gallery = DesignRoute();

  /// Scrolls the gallery to [label] and taps it.
  Future<void> tapInGallery(
    WidgetTester tester,
    TestApp app,
    String label,
  ) async {
    await tester.scrollUntilVisible(
      find.text(label),
      400,
      scrollable: find
          .descendant(
            of: find.byType(DesignView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump(); // lays the gallery out where it was scrolled to
    await tester.tap(find.text(label));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in
  }

  /// Lets every toast time out, so no timer outlives the test.
  Future<void> finishToasts(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  }

  List<Object> homeStack(TestApp app) => app.coordinator.module.homePath.stack;

  testWidgets("the gallery's sheet is pushed over the gallery: the page "
      'below does not change', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design', screen: TestScreen.phone);

    await tapInGallery(tester, app, 'Open a sheet route');
    expect(app.location.path, '/design/sheet');
    expect(homeStack(app), [gallery, DesignSheetRoute()]);
    expect(find.text('Edit todo'), findsOneWidget);
    expect(find.byType(DesignView, skipOffstage: false), findsOneWidget);
    expect(
      app.coordinator.lastNavigationCommit!.historyIntent,
      NavigationHistoryIntent.push,
    );
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  for (final (how, close)
      in <(String, Future<void> Function(WidgetTester, TestApp))>[
        (
          "the browser's back",
          (tester, app) => TestApp.drive(
            tester,
            app.coordinator.routerDelegate.setNewRoutePath(
              Uri.parse('/design'),
            ),
          ),
        ),
        (
          'the system back',
          (tester, app) =>
              TestApp.drive(tester, app.coordinator.routerDelegate.popRoute()),
        ),
        (
          'Esc',
          (tester, app) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        ),
        (
          'a tap on the scrim',
          (tester, app) => tester.tapAt(const Offset(20, 90)),
        ),
      ]) {
    testWidgets('$how closes the sheet and nothing else', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/design', screen: TestScreen.phone);
      await tapInGallery(tester, app, 'Open a sheet route');
      expect(homeStack(app), [gallery, DesignSheetRoute()]);

      await close(tester, app);
      await app.settle(tester);
      await tester.pump(const Duration(seconds: 1)); // the sheet slides away
      expect(app.location.path, '/design');
      expect(homeStack(app), [gallery]);
      expect(find.text('Edit todo'), findsNothing);
      expect(find.byType(DesignView), findsOneWidget);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });
  }

  testWidgets('the picker pops what was picked, and the gallery says so', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design', screen: TestScreen.phone);

    await tapInGallery(tester, app, 'Open a picker route');
    expect(app.location.path, '/design/sort');
    expect(homeStack(app), [gallery, DesignSortSheetRoute()]);

    await tester.tap(find.text('NEWEST'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/design');
    expect(homeStack(app), [gallery]);
    expect(find.text('Sorted by newest'), findsOneWidget);

    await finishToasts(tester);
    await app.close(tester);
  });

  // QA 2026-09-28 #10: opened from its URL, nobody waits for the pick, and
  // Apply closed the sheet without a word.
  testWidgets('opened from its URL, the picker says what was picked itself '
      '— once', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design/sort', screen: TestScreen.phone);
    await tester.pump(const Duration(seconds: 1));
    expect(homeStack(app), [gallery, DesignSortSheetRoute()]);

    await tester.tap(find.text('NEWEST'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/design');
    expect(find.text('Sorted by newest'), findsOneWidget);

    await finishToasts(tester);
    await app.close(tester);
  });

  testWidgets('opened from its URL, the dialog says what was decided itself', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/design/discard',
      screen: TestScreen.phone,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Keep it queued'));
    await app.settle(tester);
    expect(app.location.path, '/design');
    expect(find.text('Change kept in the queue'), findsOneWidget);

    await finishToasts(tester);
    await app.close(tester);
  });

  testWidgets('the dialog pops its decision, typed: Discard is true, Keep '
      'is false', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design', screen: TestScreen.phone);

    for (final (button, answer) in [
      ('Discard', true),
      ('Keep it queued', false),
    ]) {
      final decision = app.coordinator.push<bool>(DesignDiscardDialogRoute());
      await app.settle(tester);
      expect(app.location.path, '/design/discard');
      expect(homeStack(app), [gallery, DesignDiscardDialogRoute()]);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text(button));
      await app.settle(tester);
      expect(await TestApp.drive(tester, decision), answer);
      expect(app.location.path, '/design');
      expect(homeStack(app), [gallery]);
    }

    // From the gallery, the answer comes back as a toast.
    await tapInGallery(tester, app, 'Open a dialog route');
    await tester.tap(find.text('Discard'));
    await app.settle(tester);
    expect(find.text('Change discarded'), findsOneWidget);

    await finishToasts(tester);
    await app.close(tester);
  });

  for (final (url, route) in [
    ('/design/sheet', DesignSheetRoute()),
    ('/design/sort', DesignSortSheetRoute()),
    ('/design/discard', DesignDiscardDialogRoute()),
  ]) {
    testWidgets('opened by its URL, $url lies over the gallery', (
      tester,
    ) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: url, screen: TestScreen.phone);

      expect(app.location.path, url);
      expect(homeStack(app), [gallery, route]);
      expect(find.byType(DesignView, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Closed, it leaves the gallery.
      unawaited(app.coordinator.pop());
      await app.settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(app.location.path, '/design');
      expect(homeStack(app), [gallery]);

      await app.close(tester);
    });
  }

  testWidgets('from another page, the URL of a sheet brings the gallery '
      'first, and back returns to the gallery', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/', screen: TestScreen.phone);

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/design/sheet'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/design/sheet');
    expect(homeStack(app), [LandingRoute(), gallery, DesignSheetRoute()]);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  test('closed by a tap on its barrier, the dialog leaves the URL of the '
      'page below in place of its own', () {
    final coordinator = TestCoordinator();
    addTearDown(coordinator.dispose);
    DesignDiscardDialogRoute().onDidPop(null, coordinator);
    expect(coordinator.consumeHistoryIntent(), NavigationHistoryIntent.replace);
  });

  group('the routes on their own', () {
    test('each lies on the home stack over the gallery, brings the gallery '
        'when opened from its URL, and reads back from its URL', () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      for (final (route, url) in <(StackedRoute, String)>[
        (DesignSheetRoute(), '/design/sheet'),
        (DesignSortSheetRoute(), '/design/sort'),
        (DesignDiscardDialogRoute(), '/design/discard'),
      ]) {
        expect(route.layout, HomeLayout, reason: url);
        expect(route.parent, gallery, reason: url);
        expect(route.deeplinkStrategy, DeeplinkStrategy.custom, reason: url);
        expect(route.toUri().toString(), url);
        expect(await coordinator.parseRouteFromUri(Uri.parse(url)), route);
      }
      expect(gallery.layout, HomeLayout);
      expect(gallery.toUri().toString(), '/design');
    });

    testWidgets('the sheets are the design\'s sheet pages, the dialog its '
        'dialog page, each named for the log', (tester) async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      final pages = <Page<void>>[];
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            for (final route in <RouteTransition>[
              DesignSheetRoute(),
              DesignSortSheetRoute(),
              DesignDiscardDialogRoute(),
            ]) {
              pages.add(
                route
                    .transition<AppRoute>(coordinator)
                    .pageBuilder(context, ValueKey(route), const SizedBox()),
              );
            }
            return const SizedBox();
          },
        ),
      );
      expect(pages[0], isA<AppSheetPage<void>>());
      expect(pages[0].name, 'DesignSheet');
      expect(pages[1], isA<AppSheetPage<void>>());
      expect(pages[1].name, 'DesignSortSheet');
      expect(pages[2], isA<AppDialogPage<void>>());
      expect(pages[2].name, 'DesignDiscardDialog');
    });
  });
}
