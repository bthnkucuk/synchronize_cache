import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// The browser's own focus with the accessibility tree on — what QA reads
/// as `document.activeElement`, and what a screen reader follows (QA round
/// 4, N18 and N31; proposal UI-6) — measured with [WebA11y], which moves it
/// as the web engine does: only when a node's focus changes, a new route
/// node's default, the body when the element with it goes. Round C's tests
/// measured Flutter's focus alone, which was right while the browser's was
/// on the page's body.
///
/// - N31: a sheet opened by a click has the browser's focus inside before
///   the first Tab (it was on the body: a sheet's route built no node, the
///   engine had nothing to give it to);
/// - N18: closing a dialog, or a log line's sheet, gives it back to the
///   control that opened it (the row's Delete and a log line were built
///   anew under the ring their focus drew, or as the live log grew, and the
///   focus had nothing to go back to).
///
/// Each with the browser telling the page at once, a turn later, or never,
/// that the element with its focus went.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// Browser frames, and the model after each.
  Future<void> frames(WebA11y web, [int count = 60]) =>
      web.settle(frames: count, step: WebA11y.frame);

  Future<void> esc(WidgetTester tester, WebA11y web) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await frames(web);
  }

  /// Whether the browser's focus is in the route whose content [content]
  /// shows: on its node or inside it.
  bool inRoute(WidgetTester tester, WebA11y web, Finder content) {
    final route = web.domFocusRoute;
    if (route == null) return false;
    final node = tester.getSemantics(content.first);
    SemanticsNode? up = node;
    while (up != null) {
      if (up.id == route) return true;
      up = up.parent;
    }
    return false;
  }

  Future<(TestApp, String)> todos(WidgetTester tester, WebA11y web) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Keys'),
    );
    await app.settle(tester);
    await frames(web, 10);
    return (app, todo.id);
  }

  for (final told in LossTold.values) {
    final how = switch (told) {
      LossTold.atOnce => 'the loss told at once',
      LossTold.aTurnLater => 'the loss told a turn later',
      LossTold.never => 'the loss never told',
    };

    testWidgets('N18: Esc on the delete dialog a row\'s Delete opened gives '
        'the browser\'s focus back to that Delete ($how)', (tester) async {
      final web = WebA11y(tester)..lossTold = told;
      final (app, id) = await todos(tester, web);
      final delete = find.descendant(
        of: find.widgetWithText(AppListRow, 'Keys'),
        matching: find.byTooltip('Delete'),
      );

      await web.click(delete);
      await frames(web);
      expect(app.location.path, '/app/todos/$id/delete');
      expect(web.domFocusLabel, 'Delete “Keys”?', reason: 'on its title');

      await esc(tester, web);
      expect(app.location.path, '/app/todos');
      expect(
        web.domFocus,
        web.nodeOf(delete),
        reason: 'back on the row\'s Delete, not ${web.domFocusLabel}',
      );

      await app.close(tester);
      web.dispose();
    });

    testWidgets('N31 + N18: the Edit sheet opened by a click has the '
        'browser\'s focus inside, and gives it back to Edit ($how)', (
      tester,
    ) async {
      final web = WebA11y(tester)..lossTold = told;
      final (app, id) = await todos(tester, web);
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(
          Uri.parse('/app/todos/$id'),
        ),
      );
      await frames(web, 20);
      final edit = find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.byTooltip('Edit'),
      );

      await web.click(edit);
      await frames(web);
      expect(app.location.path, '/app/todos/$id/edit');
      expect(
        inRoute(tester, web, find.text('Edit todo')),
        isTrue,
        reason:
            'the sheet has the browser\'s focus before the first Tab, '
            'not ${web.domFocus ?? 'the body'}',
      );

      await esc(tester, web);
      expect(app.location.path, '/app/todos/$id');
      expect(web.domFocus, web.nodeOf(edit), reason: 'back on Edit');

      await app.close(tester);
      web.dispose();
    });

    testWidgets('N31: the sync panel opened from the pill has the browser\'s '
        'focus inside ($how)', (tester) async {
      final web = WebA11y(tester)..lossTold = told;
      final (app, _) = await todos(tester, web);

      // The pill's node has no tap of its own: the browser passes the click
      // to the page as a pointer's.
      await tester.tap(find.byType(AppStatusPill));
      await frames(web);
      expect(find.byType(SyncPanelView), findsOneWidget);
      expect(
        inRoute(tester, web, find.byType(SyncPanelView)),
        isTrue,
        reason: 'not ${web.domFocus ?? 'the body'}',
      );

      await esc(tester, web);
      expect(find.byType(SyncPanelView), findsNothing, reason: 'Esc closed it');

      await TestApp.letToastsGo(tester);
      await app.close(tester);
      web.dispose();
    });

    testWidgets('N18: Esc on /logs/clear gives the browser\'s focus back to '
        '"Clear the log"; a log line\'s sheet has it inside, and gives it '
        'back to the line, though the live log grew meanwhile ($how)', (
      tester,
    ) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/logs');
      await frames(web, 20);
      final clear = find.descendant(
        of: find.byType(LogsView),
        matching: find.byTooltip('Clear the log'),
      );

      await web.click(clear);
      await frames(web);
      expect(app.location.path, '/logs/clear');
      await esc(tester, web);
      expect(app.location.path, '/logs');
      expect(web.domFocus, web.nodeOf(clear), reason: 'back on Clear the log');

      final line = find
          .descendant(
            of: find.byType(LogsView),
            matching: find.byType(AppListRow),
          )
          .first;
      final lineNode = web.nodeOf(line);
      final said = web.domFocusLabel;
      await web.click(line);
      await frames(web);
      expect(app.location.path, startsWith('/logs/'), reason: 'the line');
      expect(web.domFocusRoute, isNotNull, reason: 'in the line\'s sheet');
      expect(web.domFocusLabel, isNot(said));

      await esc(tester, web);
      expect(app.location.path, '/logs');
      expect(
        web.domFocus,
        lineNode,
        reason: 'back on the line, not ${web.domFocusLabel}',
      );

      await app.close(tester);
      web.dispose();
    });
  }
}
