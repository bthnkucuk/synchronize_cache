import 'dart:async';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// QA round 3's window findings: N24 — the maximize button of a window the
/// reader was not in marked it maximized and left it in the row; N23 —
/// closing a window slid the next one's × under the pointer, hovered, its
/// tooltip showing (a double click closed two windows).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder inWindow(String id, Finder finder) => find.descendant(
    of: find.byKey(ValueKey<String>('app-window-row:$id')),
    matching: finder,
  );

  DemoWindows windowsOf(TestApp app) => app.coordinator.module.windows;

  bool shown(WidgetTester tester, String id) => !tester
      .widget<Offstage>(
        find
            .descendant(
              of: find.byKey(ValueKey<String>('app-window-row:$id')),
              matching: find.byType(Offstage),
            )
            .first,
      )
      .offstage;

  Future<TestApp> threeWindows(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs/testing');
    await TestApp.drive(tester, app.site.openSection(AppSection.demo));
    await app.settle(tester);
    for (var i = 0; i < 2; i++) {
      await TestApp.drive(tester, DemoWindowsView.openNext(app.coordinator));
      await app.settle(tester);
    }
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('A')!),
    );
    await app.settle(tester);
    return app;
  }

  for (final tree in [false, true]) {
    testWidgets('N24: "Maximize" on a window the reader is not in puts them in '
        'it, and it fills the page at once (${tree ? 'the accessibility tree '
                  'on: a click is a tap of its node' : 'a pointer'})', (
      tester,
    ) async {
      final semantics = tree ? tester.ensureSemantics() : null;
      final app = await threeWindows(tester);
      expect(windowsOf(app).focused.id, 'A');

      final maximize = inWindow('B', find.byTooltip('Maximize'));
      if (tree) {
        // No pointer reaches the page: the browser taps the button's node.
        tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
          tester.getSemantics(maximize).id,
          SemanticsAction.tap,
        );
      } else {
        await tester.tap(maximize);
      }
      await app.settle(tester);

      expect(windowsOf(app).focused.id, 'B');
      expect(shown(tester, 'B'), isTrue);
      expect(shown(tester, 'A'), isFalse, reason: 'B fills the row alone');
      expect(shown(tester, 'C'), isFalse);
      expect(inWindow('B', find.byTooltip('Restore')), findsOneWidget);

      await app.close(tester);
      semantics?.dispose();
    });
  }

  testWidgets('N23: after a window\'s × closed it, the × that slid under '
      'the pointer is not hovered, shows no tooltip and takes no click until '
      'the pointer moves', (tester) async {
    final app = await threeWindows(tester);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('C')!),
    );
    await app.settle(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    // The last window's ×: closing it puts the one before it where it was.
    final at = tester.getCenter(
      inWindow('C', find.byTooltip('Close Device C')),
    );
    await mouse.addPointer(location: at);
    await mouse.moveTo(at);
    await tester.pump(const Duration(seconds: 2));

    await mouse.down(at);
    await mouse.up();
    await app.settle(tester);
    expect(windowsOf(app).all.map((w) => w.id), ['A', 'B']);
    final nextClose = tester.getCenter(
      inWindow('B', find.byTooltip('Close Device B')),
    );
    expect(
      (nextClose - at).distance,
      lessThan(8),
      reason: "B's × slid under the pointer — QA's case",
    );
    await tester.pump(const Duration(seconds: 2));
    expect(
      find.text('Close Device B'),
      findsNothing,
      reason: 'no tooltip of the × that slid under the pointer',
    );

    // The second click of a double click does not close B.
    await mouse.down(at);
    await mouse.up();
    await app.settle(tester);
    expect(windowsOf(app).all.map((w) => w.id), ['A', 'B']);

    // Once the pointer moves, B's × is B's × again.
    await mouse.moveTo(at + const Offset(0, 12));
    await tester.pump();
    await mouse.moveTo(at + const Offset(6, 0));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Close Device B'), findsOneWidget);

    await app.close(tester);
  });

  // QA round 3's N25: tooltips stayed painted after their widget went — a
  // "Delete" behind the Edit sheet's barrier, a chip's tooltip over another
  // tab after a tab change and a maximize. A hovered tooltip goes when the
  // pointer leaves; with the accessibility tree on, the browser's elements
  // take the pointer, and the leave never reached the app. A tooltip made
  // visible by hand stays the same way until something dismisses it.
  testWidgets('N25: a tooltip that shows goes when a sheet opens over it, '
      'when the tab changes, and when the window is maximized', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Hovered'),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}'),
      ),
    );
    await app.settle(tester);
    Future<void> show(String tooltip) async {
      tester
          .state<AppTooltipState>(
            find
                .ancestor(
                  of: find.byTooltip(tooltip).first,
                  matching: find.byType(AppTooltip),
                )
                .first,
          )
          .ensureTooltipVisible();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(tooltip), findsOneWidget, reason: '$tooltip shows');
    }

    await show('Delete');
    final edit = await TestApp.drive(
      tester,
      Future.value(
        app.coordinator.parseRouteFromUri(
          Uri.parse('/app/todos/${todo.id}/edit'),
        ),
      ),
    );
    // What the Edit button does; the push completes when the sheet closes.
    unawaited(app.coordinator.push(edit!));
    await app.settle(tester);
    expect(find.text('Delete'), findsNothing, reason: 'the sheet opened');
    await TestApp.drive(tester, app.coordinator.tryPop());
    await app.settle(tester);

    await show('Delete');
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/notes')),
    );
    await app.settle(tester);
    expect(find.text('Delete'), findsNothing, reason: 'the tab changed');

    await show('Maximize');
    await tester.tap(find.byTooltip('Maximize'));
    await app.settle(tester);
    expect(find.text('Maximize'), findsNothing, reason: 'maximized');

    await app.close(tester);
  });
}
