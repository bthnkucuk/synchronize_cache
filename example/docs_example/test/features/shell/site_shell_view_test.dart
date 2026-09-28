import 'dart:async';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The site's frame is its layout route's (`SiteShellLayout` →
/// `SiteShellView`), not a frame widget: the masthead, the rail or the
/// bottom bar, the section on screen — selected by the router, capped where
/// the section wants it — in one tree at every width.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  double railEdge(WidgetTester tester) =>
      tester.getSize(find.byType(NavigationRail)).width + AppTokens.borderWidth;

  Rect windowFrame(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey('app-window-frame')));

  testWidgets("on a desktop the demo's window stops at its own width, "
      'centred in the whole section; the docs take the whole width', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final width = TestScreen.desktop.size.width;
    final free = width - railEdge(tester);

    // The section is the whole width: the window keeps its own margins.
    expect(tester.getSize(find.byType(DemoTabsView)).width, free);
    final window = windowFrame(tester);
    expect(window.width, AppTokens.windowMaxWidth);
    expect(
      window.left,
      closeTo(railEdge(tester) + (free - window.width) / 2, 0.5),
    );

    await app.coordinator.navigate(DocsIndexRoute());
    await app.settle(tester);
    expect(
      tester.getSize(find.byType(DocsView)).width,
      width - railEdge(tester),
    );

    await app.close(tester);
  });

  for (final closing in [false, true]) {
    testWidgets('on a desktop with the demo on screen, the docs\' contents '
        'sheet ${closing ? 'still closing' : 'left open'} in their section '
        'is laid out in the width it has: no overflow', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/docs/quick-start/contents');
      expect(find.byType(AppSheetSurface), findsOneWidget);

      if (closing) {
        // Closed, and the demo opened while the sheet slides away.
        unawaited(app.coordinator.tryPop());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }
      unawaited(app.coordinator.openSection(AppSection.demo));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull, reason: 'frame $i');
      }
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(tester.takeException(), isNull);

      // The sheet, where it still is, is as wide as the docs' section holds.
      final sheet = find.byType(AppSheetSurface, skipOffstage: false);
      if (sheet.evaluate().isNotEmpty) {
        expect(tester.getSize(sheet).width, AppTokens.sheetMaxWidth);
      }

      await app.close(tester);
    });
  }

  testWidgets("on a tablet the demo's window fills the section but for its "
      'margins', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.tablet);
    final free = TestScreen.tablet.size.width - railEdge(tester);
    expect(tester.getSize(find.byType(DemoTabsView)).width, free);
    expect(windowFrame(tester).width, free - 2 * AppTokens.spaceMd);
    await app.close(tester);
  });

  testWidgets('the selected destination is the router\'s: back and forward '
      'move it, and a tap opens the section', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/logs');
    int selected() => tester
        .widget<NavigationRail>(find.byType(NavigationRail))
        .selectedIndex!;
    expect(selected(), 3);

    // The browser's back or forward, to a page of the docs.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/docs/testing'),
      ),
    );
    await app.settle(tester);
    expect(selected(), 1);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Home'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/');
    expect(selected(), 0);

    await app.close(tester);
  });

  testWidgets('a phone gets the bottom bar, one masthead, one scaffold', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs', screen: TestScreen.phone);
    expect(find.byType(SiteShellView), findsOneWidget);
    expect(find.byType(AppBottomBar), findsOneWidget);
    expect(find.byType(AppNavRail), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    await app.close(tester);
  });

  testWidgets('one tree at every width: from a phone to a desktop and back, '
      'the pushed sheet and what was typed in it stay', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design', screen: TestScreen.phone);
    unawaited(app.coordinator.push(DesignSheetRoute()));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in
    await tester.enterText(find.byKey(const ValueKey('title')), 'Buy milk');
    await tester.pump();
    Element section() => tester.element(find.byKey(const ValueKey('section')));
    final before = section();

    for (final screen in [TestScreen.desktop, TestScreen.phone]) {
      tester.view.physicalSize = screen.size;
      await app.settle(tester);
      expect(tester.takeException(), isNull, reason: screen.name);
      expect(app.location.path, '/design/sheet', reason: screen.name);
      expect(app.coordinator.module.homePath.stack, [
        DesignRoute(),
        DesignSheetRoute(),
      ], reason: screen.name);
      expect(find.text('Buy milk'), findsOneWidget, reason: screen.name);
      expect(identical(section(), before), isTrue, reason: screen.name);
      expect(find.byType(AppBar), findsOneWidget, reason: screen.name);
      expect(
        find.byType(AppNavRail),
        screen == TestScreen.phone ? findsNothing : findsOneWidget,
      );
      expect(
        find.byType(AppBottomBar),
        screen == TestScreen.phone ? findsOneWidget : findsNothing,
      );
    }

    await app.close(tester);
  });

  testWidgets("a docs page keeps its state when the window grows room for "
      'the sidebar and the headings, and loses it again', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/docs/quick-start',
      screen: TestScreen.phone,
    );
    final article = tester.state(find.byType(DocArticle));

    for (final screen in [TestScreen.desktop, TestScreen.phone]) {
      tester.view.physicalSize = screen.size;
      await app.settle(tester);
      expect(tester.takeException(), isNull, reason: screen.name);
      expect(
        identical(tester.state(find.byType(DocArticle)), article),
        isTrue,
        reason: screen.name,
      );
    }

    await app.close(tester);
  });
}
