import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// QA round 4's N23 with the accessibility tree on: a double click on a
/// window's × closed two windows — or, with two, the second click landed on
/// the lone window's "Back to the site" and left the demo. With the tree on
/// the browser turns a click into the button's semantics tap, which no hit
/// test sees: round C's still-pointer guard (the pointer's spot takes no
/// hit until it moves) never met it. For a double click's while after a
/// window goes, the windows' buttons take no tap — a pointer's or a screen
/// reader's.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder inWindow(String id, Finder finder) => find.descendant(
    of: find.byKey(ValueKey<String>('app-window-row:$id')),
    matching: finder,
  );

  DemoWindows windowsOf(TestApp app) => app.coordinator.module.windows;

  /// A click through the accessibility tree: the node's tap.
  void tap(WidgetTester tester, Finder finder) => tester
      .binding
      .renderViews
      .first
      .owner!
      .semanticsOwner!
      .performAction(tester.getSemantics(finder).id, SemanticsAction.tap);

  Future<TestApp> windows(WidgetTester tester, int count) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs/testing');
    await TestApp.drive(tester, app.site.openSection(AppSection.demo));
    await app.settle(tester);
    for (var i = 1; i < count; i++) {
      await TestApp.drive(tester, DemoWindowsView.openNext(app.coordinator));
      await app.settle(tester);
    }
    return app;
  }

  testWidgets('N23, the tree on: the second click of a double click on a '
      'window\'s × closes nothing; a while later the × is a × again', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await windows(tester, 3);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('C')!),
    );
    await app.settle(tester);

    tap(tester, inWindow('C', find.byTooltip('Close Device C')));
    // The browser's next click, a double click's second: one frame later,
    // on B's ×, slid where C's was.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(windowsOf(app).all.map((w) => w.id), ['A', 'B']);
    tap(tester, inWindow('B', find.byTooltip('Close Device B')));
    await tester.pump(const Duration(milliseconds: 16));
    await app.settle(tester);
    expect(windowsOf(app).all.map((w) => w.id), [
      'A',
      'B',
    ], reason: 'one click, one window');

    await tester.pump(const Duration(seconds: 1));
    tap(tester, inWindow('B', find.byTooltip('Close Device B')));
    await app.settle(tester);
    expect(windowsOf(app).all.map((w) => w.id), ['A'], reason: 'a × again');

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets('N23, the tree on: with two windows the second click does not '
      'land on the lone window\'s "Back to the site"', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await windows(tester, 2);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('B')!),
    );
    await app.settle(tester);

    tap(tester, inWindow('B', find.byTooltip('Close Device B')));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(windowsOf(app).all.map((w) => w.id), ['A']);
    tap(tester, inWindow('A', find.byTooltip('Back to the site')));
    await tester.pump(const Duration(milliseconds: 16));
    await app.settle(tester);
    expect(
      app.site.section,
      AppSection.demo,
      reason: 'still in the demo: the second click closed nothing',
    );
    expect(windowsOf(app).all.map((w) => w.id), ['A']);

    await app.close(tester);
    semantics.dispose();
  });
}
