import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The search palette's motion: it comes in over [AppMotion.slow] with the
/// scrim darkening under it, and every way of closing it — Esc, the scrim,
/// the close key, ⌘K or Ctrl+K again, the browser's back, the system back,
/// a result picked — plays it out: the palette and its scrim are still
/// there, going, a moment later, and gone once the exit has run.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());
  tearDown(SearchRoute.forgetLast);

  Future<TestApp> opened(WidgetTester tester) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await app.pump(tester, location: '/docs/sync-engine');
    return app;
  }

  /// The scrims on screen, how dark each is.
  List<double> scrims(WidgetTester tester) => [
    for (final barrier in tester.widgetList<AnimatedModalBarrier>(
      find.byType(AnimatedModalBarrier),
    ))
      if ((barrier.color.value?.a ?? 0) > 0) barrier.color.value!.a,
  ];

  /// Taps the masthead's search and pumps until the palette is on the
  /// navigator: its route, just starting to come in.
  Future<ModalRoute<Object?>> startOpening(WidgetTester tester) async {
    await tester.tap(find.byType(AppSearchTrigger));
    for (var i = 0; i < 20 && find.byType(AppPalette).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    return ModalRoute.of(tester.element(find.byType(AppPalette)))!;
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? modifier,
  }) async {
    if (modifier != null) await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    if (modifier != null) await tester.sendKeyUpEvent(modifier);
  }

  testWidgets('it comes in over the design\'s slow motion, the scrim '
      'darkening with it', (tester) async {
    final app = await opened(tester);
    final route = await startOpening(tester);
    expect(route.transitionDuration, AppMotion.slow);
    expect(route.reverseTransitionDuration, AppPalettePage.exitDuration);
    expect(route.animation!.status, AnimationStatus.forward);

    await tester.pump(AppMotion.slow ~/ 2);
    expect(route.animation!.status, AnimationStatus.forward);
    final halfway = scrims(tester);
    expect(halfway, hasLength(1));

    await tester.pump(AppMotion.slow ~/ 2 + const Duration(milliseconds: 20));
    expect(route.animation!.status, AnimationStatus.completed);
    final full = scrims(tester).single;
    expect(halfway.single, greaterThan(0));
    expect(halfway.single, lessThan(full));

    await app.close(tester);
  });

  for (final (how, close)
      in <(String, Future<void> Function(WidgetTester, TestApp))>[
        (
          'Esc',
          (tester, app) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        ),
        (
          'a tap on the scrim',
          (tester, app) => tester.tapAt(const Offset(12, 880)),
        ),
        (
          'the close key',
          (tester, app) => tester.tap(find.byTooltip('Close (Esc)')),
        ),
        (
          '⌘K again',
          (tester, app) => press(
            tester,
            LogicalKeyboardKey.keyK,
            modifier: LogicalKeyboardKey.metaLeft,
          ),
        ),
        (
          'Ctrl+K again',
          (tester, app) => press(
            tester,
            LogicalKeyboardKey.keyK,
            modifier: LogicalKeyboardKey.controlLeft,
          ),
        ),
        (
          "the browser's back",
          (tester, app) async {
            await app.coordinator.routerDelegate.setNewRoutePath(
              Uri.parse('/docs/sync-engine'),
            );
          },
        ),
        (
          'the system back',
          (tester, app) async {
            await app.coordinator.routerDelegate.popRoute();
          },
        ),
        (
          'a result picked',
          (tester, app) => tester.tap(
            find
                .descendant(
                  of: find.byType(AppPalette),
                  matching: find.byType(AppListRow),
                )
                .first,
          ),
        ),
      ]) {
    testWidgets('$how plays the palette out: going, scrim and all, 50 ms '
        'later, gone once the exit has run', (tester) async {
      final app = await opened(tester);
      final route = await startOpening(tester);
      await tester.pump(AppMotion.slow);
      await tester.pump(const Duration(milliseconds: 100));
      expect(route.animation!.status, AnimationStatus.completed);

      await close(tester, app);
      await tester.pump(const Duration(milliseconds: 50));
      expect(route.animation!.status, AnimationStatus.reverse, reason: how);
      expect(find.byType(AppPalette), findsOneWidget, reason: how);
      expect(scrims(tester), hasLength(1), reason: how);

      await tester.pump(AppPalettePage.exitDuration);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(AppPalette), findsNothing, reason: how);
      expect(scrims(tester), isEmpty, reason: how);
      expect(route.animation!.status, AnimationStatus.dismissed, reason: how);

      await app.settle(tester);
      await app.close(tester);
    });
  }
}
