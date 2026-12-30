import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The rail's selection (QA 2026-09-28 #5): the section on screen, and
/// nothing else — never two at once, not for a frame, and none for a page
/// that is no section's own, the 404.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());
  tearDown(SearchRoute.forgetLast);

  Future<TestApp> opened(WidgetTester tester, String location) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await app.pump(tester, location: location);
    return app;
  }

  /// The destinations the rail draws a sticker under — the selected look —
  /// however it draws it: an indicator on its way in or still there on its
  /// way out, or a sticker of its own. Each sits right above its label.
  List<String> stickered(WidgetTester tester) {
    final rail = find.byType(NavigationRail);
    final stickers = [
      for (final element
          in find
              .descendant(of: rail, matching: find.byType(NavigationIndicator))
              .evaluate())
        if ((element.widget as NavigationIndicator).animation.value > 0.01)
          tester.getRect(find.byWidget(element.widget)),
      for (final element
          in find
              .descendant(
                of: rail,
                matching: find.byKey(const ValueKey('AppNavRail sticker')),
              )
              .evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ];
    final labels = {
      for (final label in ['Home', 'Docs', 'App', 'Logs'])
        label: tester.getRect(
          find.descendant(of: rail, matching: find.text(label)),
        ),
    };
    return [
      for (final MapEntry(key: label, value: text) in labels.entries)
        if (stickers.any(
          (sticker) =>
              sticker.bottom <= text.top + 1 &&
              text.top - sticker.bottom < AppTokens.spaceMd,
        ))
          label,
    ];
  }

  Future<void> commandK(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  }

  testWidgets('the 404 is no section of the rail: nothing is selected, '
      'with the palette over it too, and the page stays under the '
      'palette', (tester) async {
    final app = await opened(tester, '/nowhere');
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.selectedIndex, isNull);
    expect(stickered(tester), isEmpty);

    await commandK(tester);
    await app.settle(tester);
    expect(app.coordinator.root.activeRoute, isA<SearchRoute>());
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      isNull,
    );
    expect(stickered(tester), isEmpty);
    // Mounted and painted under the scrim: its few lines sit in the middle
    // of the window, where the palette is.
    expect(find.byType(NotFoundView), findsOneWidget);
    final page = tester.getRect(find.text('Nothing lives at /nowhere'));
    final palette = tester.getRect(find.byType(AppPalette));
    expect(palette.intersect(page), page);

    await app.close(tester);
  });

  testWidgets('from Home to a result in the docs and back: one section is '
      'selected at every frame', (tester) async {
    final app = await opened(tester, '/');
    expect(stickered(tester), ['Home']);

    await commandK(tester);
    await app.settle(tester);
    await tester.enterText(
      find.descendant(
        of: find.byType(AppPalette),
        matching: find.byType(TextField),
      ),
      'cursor',
    );
    await tester.pump(const Duration(milliseconds: 100));
    await app.settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(stickered(tester), hasLength(1), reason: 'frame $i');
    }
    expect(stickered(tester), ['Docs']);

    // The browser's back, while the page it left is still settling.
    final back = app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(stickered(tester), hasLength(1), reason: 'frame $i');
    }
    await TestApp.drive(tester, back);
    await app.settle(tester);
    expect(stickered(tester), ['Home']);

    await app.close(tester);
  });
}
