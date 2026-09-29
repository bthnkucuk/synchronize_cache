import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// QA round 4's N30 (P2), as QA met it: a row's "Delete" hovered in the
/// Todos list until its tooltip showed, another row clicked — the list's tab
/// goes out of sight, the item's tab opens — and the "Delete" tooltip stayed
/// painted on the item's tab, over the sheets opened there, while every Esc
/// of the app went to it: the Edit sheet, the delete dialog, the sync panel
/// did not close by Esc until the list's tab was shown again. With the
/// accessibility tree on and off.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const frame = Duration(milliseconds: 16);

  /// A tooltip saying [message] on screen: its box in the overlay, whether
  /// or not what it points at is out of sight.
  Finder showing(String message) => find.text(message, skipOffstage: false);

  Future<void> frames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(frame);
    }
  }

  /// The Todos list with two todos, "Hovered" and "Opened", the mouse on
  /// "Hovered"'s Delete until its tooltip shows.
  Future<(TestApp, TestGesture, String)> hovered(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todos = app.session.value.session!.todos;
    await TestApp.drive(tester, todos.create(title: 'Hovered'));
    final opened = await TestApp.drive(tester, todos.create(title: 'Opened'));
    await app.settle(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(
        find.descendant(
          of: find.widgetWithText(AppListRow, 'Hovered'),
          matching: find.byTooltip('Delete'),
        ),
      ),
    );
    await frames(tester, 45);
    expect(showing('Delete'), findsOneWidget, reason: 'the tooltip shows');
    return (app, mouse, opened.id);
  }

  /// A click on "Opened" as a browser sends it: the pointer moves there,
  /// presses and releases at once — the press starts the tooltip's fade,
  /// the release opens the todo in a tab of its own, and the list's tab
  /// goes out of sight a frame later, before the fade has run.
  Future<void> openOther(
    WidgetTester tester,
    TestGesture mouse,
    TestApp app,
    String id,
  ) async {
    final row = tester.getCenter(find.text('Opened'));
    await mouse.moveTo(row);
    await mouse.down(row);
    await mouse.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    await frames(tester, 30);
    expect(app.location.path, '/app/todos/$id', reason: 'the todo\'s tab');
  }

  testWidgets('N30: the list\'s "Delete" tooltip does not stay over the '
      'item\'s tab, and Esc closes the Edit sheet opened there', (
    tester,
  ) async {
    final (app, mouse, id) = await hovered(tester);
    await openOther(tester, mouse, app, id);
    expect(
      showing('Delete'),
      findsNothing,
      reason: 'nothing of the hidden tab is painted over this one',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.byTooltip('Edit'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id/edit');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id', reason: 'Esc closed it');

    await app.close(tester);
  });

  testWidgets('N30, the tree on: the sync panel opened over the item\'s tab '
      'closes by Esc', (tester) async {
    final web = WebA11y(tester);
    final (app, mouse, id) = await hovered(tester);
    await openOther(tester, mouse, app, id);
    await web.settle();
    expect(showing('Delete'), findsNothing);

    // The pill's node has no tap of its own: the browser passes the click
    // to the page as a pointer's.
    await tester.tap(find.byType(AppStatusPill));
    await web.settle();
    expect(find.byType(SyncPanelView), findsOneWidget);
    await web.key(LogicalKeyboardKey.escape);
    expect(
      find.byType(SyncPanelView),
      findsNothing,
      reason: 'Esc closed the panel',
    );
    expect(app.location.path, '/app/todos/$id');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
    web.dispose();
  });
}
