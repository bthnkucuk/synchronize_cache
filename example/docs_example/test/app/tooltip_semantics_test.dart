import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// QA round 5's N34 (P2) and the rest of N18, with the accessibility tree
/// on: a tooltip that showed put its box's text at the root of the
/// semantics tree, and the page's whole subtree under a new node. In the
/// page that is a move of an element the browser's focus is in: the
/// browser blurred it — a Tab-focused control lost the focus to the body,
/// the focus given back to a dialog's opener was lost again ~0.27 s later
/// when the opener's own tooltip showed under the resting pointer — and a
/// focused text field had its whole text selected, so the next key replaced
/// it. Proposal TT-2: the tooltip's box stays out of the tree (its message
/// is the control's own, `tooltip:`); UI-7: the model knows a DOM move.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<void> frames(WebA11y web, [int count = 60]) =>
      web.settle(frames: count, step: WebA11y.frame);

  /// Every element of the page — every node not merged into another —
  /// and its parent's.
  Map<int, int?> elements(WidgetTester tester) {
    final root = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!;
    final parents = <int, int?>{};
    void visit(SemanticsNode node) {
      parents[node.id] = node.parent?.id;
      node.visitChildren((child) {
        if (!child.isMergedIntoParent) visit(child);
        return true;
      });
    }

    visit(root);
    return parents;
  }

  /// The labels of every element — a tooltip's box, if it were one, is.
  List<String> labels(WidgetTester tester) {
    final root = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!;
    final found = <String>[];
    void visit(SemanticsNode node) {
      final label = node.getSemanticsData().label;
      if (label.isNotEmpty) found.add(label);
      node.visitChildren((child) {
        if (!child.isMergedIntoParent) visit(child);
        return true;
      });
    }

    visit(root);
    return found;
  }

  /// A mouse, resting on [finder] — a person's pointer after a click.
  Future<TestGesture> restOn(WidgetTester tester, Finder finder) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(finder));
    return mouse;
  }

  /// The Todos list with three todos, as QA had it.
  Future<TestApp> todos(WidgetTester tester, WebA11y web) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todos = app.session.value.session!.todos;
    for (final title in ['alpha', 'beta', 'gamma']) {
      await TestApp.drive(tester, todos.create(title: title));
    }
    await app.settle(tester);
    await frames(web, 10);
    return app;
  }

  Finder deleteOf(String title) => find.descendant(
    of: find.widgetWithText(AppListRow, title),
    matching: find.byTooltip('Delete'),
  );

  /// The tooltip [message] painted: its box in the overlay.
  Finder painted(String message) => find.descendant(
    of: find.byType(Overlay).first,
    matching: find.text(message),
  );

  testWidgets('TT-2: a tooltip that shows moves nothing in the tree and adds '
      'nothing to it — its message is the control\'s own', (tester) async {
    final web = WebA11y(tester);
    final app = await todos(tester, web);
    final before = elements(tester);

    await restOn(tester, deleteOf('gamma'));
    await frames(web);
    expect(painted('Delete'), findsOneWidget, reason: 'the tooltip shows');

    final showing = elements(tester);
    expect(
      [
        for (final MapEntry(key: id, value: parent) in before.entries)
          if (showing.containsKey(id) && showing[id] != parent)
            '$id: $parent → ${showing[id]}',
      ],
      isEmpty,
      reason: 'no element moved (QA: the page\'s container under a new node)',
    );
    expect(
      showing.keys.where((id) => showing[id] == 0),
      before.keys.where((id) => before[id] == 0),
      reason: 'the root keeps its children',
    );
    expect(
      labels(tester),
      isNot(contains('Delete')),
      reason: 'the box is no node: "Delete" is the buttons\' tooltip',
    );
    expect(
      tester.getSemantics(deleteOf('gamma')),
      matchesSemantics(
        tooltip: 'Delete',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );

    await app.close(tester);
    web.dispose();
  });

  testWidgets('N34: a control the keyboard focused keeps the browser\'s '
      'focus while the pointer rests on another\'s tooltip', (tester) async {
    final web = WebA11y(tester);
    final app = await todos(tester, web);
    for (var i = 0; i < 40; i++) {
      if (web.domFocusLabel == 'Mark “alpha” done') break;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await frames(web, 2);
    }
    expect(web.domFocusLabel, 'Mark “alpha” done', reason: 'Tab reached it');
    await frames(web);
    final focused = web.domFocus;

    await restOn(tester, deleteOf('gamma'));
    await frames(web);
    expect(painted('Delete'), findsOneWidget, reason: 'the tooltip shows');
    expect(web.movedFocus, isEmpty, reason: web.trace.reversed.join('\n'));
    expect(web.domFocus, focused, reason: 'QA: document.activeElement BODY');

    await app.close(tester);
    web.dispose();
  });

  testWidgets('N34: a text field keeps its caret — and its text — while the '
      'sheet\'s × shows its tooltip', (tester) async {
    final web = WebA11y(tester);
    final app = await todos(tester, web);
    final beta = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'qa5 beta'),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${beta.id}/edit'),
      ),
    );
    await frames(web);
    final title = find.descendant(
      of: find.widgetWithText(TextField, 'Title'),
      matching: find.byType(EditableText),
    );
    await web.click(title);
    await frames(web, 10);
    expect(web.domFocus, web.nodeOf(title), reason: 'the field has it');

    await restOn(tester, find.byTooltip('Close'));
    await frames(web);
    expect(painted('Close'), findsOneWidget, reason: 'the tooltip shows');
    expect(
      web.caretsLost,
      isEmpty,
      reason: 'QA: the whole title selected, "w" typed → "w"',
    );
    expect(web.domFocus, web.nodeOf(title));

    await app.close(tester);
    web.dispose();
  });

  for (final told in LossTold.values) {
    final how = switch (told) {
      LossTold.atOnce => 'the loss told at once',
      LossTold.aTurnLater => 'the loss told a turn later',
      LossTold.never => 'the loss never told',
    };

    testWidgets('N18: Esc on the delete dialog gives the browser\'s focus '
        'back to the row\'s Delete, and it stays there while the pointer '
        'rests on it and its tooltip shows ($how)', (tester) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = await todos(tester, web);
      final delete = deleteOf('alpha');

      await restOn(tester, delete);
      await web.click(delete);
      await frames(web);
      expect(app.location.path, endsWith('/delete'));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(web, 90);
      expect(app.location.path, '/app/todos');
      expect(painted('Delete'), findsOneWidget, reason: 'its tooltip shows');
      expect(
        web.domFocus,
        web.nodeOf(delete),
        reason:
            'still on Delete, not ${web.domFocusLabel ?? 'the body'}\n'
            '${web.trace.reversed.take(12).join('\n')}',
      );

      await app.close(tester);
      web.dispose();
    });

    testWidgets('N18: Esc on /logs/clear gives the browser\'s focus back to '
        '"Clear the log", and it stays there while the pointer rests on it '
        '($how)', (tester) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/logs');
      await frames(web, 20);
      final clear = find.descendant(
        of: find.byType(LogsView),
        matching: find.byTooltip('Clear the log'),
      );

      await restOn(tester, clear);
      await web.click(clear);
      await frames(web);
      expect(app.location.path, '/logs/clear');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(web, 90);
      expect(app.location.path, '/logs');
      expect(
        painted('Clear the log'),
        findsOneWidget,
        reason: 'its tooltip shows',
      );
      expect(
        web.domFocus,
        web.nodeOf(clear),
        reason:
            'still on Clear the log, not ${web.domFocusLabel ?? 'the body'}',
      );

      await app.close(tester);
      web.dispose();
    });
  }
}
