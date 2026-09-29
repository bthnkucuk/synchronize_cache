import 'dart:ui';

import 'package:docs_example/core/lost_focus_keys.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The keyboard after a sheet or a dialog of the demo closes: the focus is
/// back where it was when it opened, and the keys work at once.
///
/// On the web the element that has the browser's focus goes with the sheet
/// — the × that was clicked — so the page loses the focus, and Flutter parks
/// its own on the root scope, where no shortcut hears a key: ⌘K and Alt+W
/// did nothing until the reader clicked the page (QA 2026-09-28 #3). The
/// tests say so to the app the way the browser does, with a view that lost
/// the focus.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// A todo's tab, with its Edit button focused — the keyboard's way to it.
  Future<(TestApp, String, FocusNode)> todoTab(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Keys'),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}'),
      ),
    );
    await app.settle(tester);
    // The button's own focus node: the nearest one above its icon.
    final edit = Focus.of(
      tester.element(
        find.descendant(
          of: find.descendant(
            of: find.byType(TodoDetailView),
            matching: find.byTooltip('Edit'),
          ),
          matching: find.byType(Icon),
        ),
      ),
    );
    edit.requestFocus();
    await tester.pump();
    expect(edit.hasPrimaryFocus, isTrue);
    return (app, todo.id, edit);
  }

  /// What the browser does when the element with its focus is removed with
  /// the sheet: the page has no focus any more.
  void pageLosesFocus(WidgetTester tester) =>
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.unfocused,
          direction: ViewFocusDirection.undefined,
        ),
      );

  Future<void> altW(WidgetTester tester, TestApp app) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await app.settle(tester);
  }

  Future<void> commandK(WidgetTester tester, TestApp app) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await app.settle(tester);
  }

  testWidgets('a sheet closed with its ×: the focus is back on the button '
      'that opened it, and ⌘K opens the search at once', (tester) async {
    final (app, id, edit) = await todoTab(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id/edit');

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    pageLosesFocus(tester);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/app/todos/$id');
    expect(edit.hasPrimaryFocus, isTrue);

    await commandK(tester, app);
    expect(app.coordinator.root.activeRoute, isA<SearchRoute>());

    await app.close(tester);
  });

  testWidgets('a sheet closed with its ×: Alt+W closes the tab at once', (
    tester,
  ) async {
    final (app, id, _) = await todoTab(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id/edit');

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    pageLosesFocus(tester);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    await altW(tester, app);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  // QA 2026-09-28 F23: the page lost the browser's focus — a click on an
  // empty part of it — and the focus is parked on the root scope, where no
  // shortcut hears a key.
  testWidgets('the page lost the focus: Alt+W still closes the tab and ⌘K '
      'still opens the search, with no click first', (tester) async {
    final (app, id, _) = await todoTab(tester);
    pageLosesFocus(tester);
    await app.settle(tester);
    expect(LostFocusKeys.focusLost, isTrue);

    await commandK(tester, app);
    expect(app.coordinator.root.activeRoute, isA<SearchRoute>());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos/$id');

    pageLosesFocus(tester);
    await app.settle(tester);
    expect(LostFocusKeys.focusLost, isTrue);
    await altW(tester, app);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  // QA 2026-09-28 F6 + F23: opened by its URL, the sheet has the keyboard;
  // Esc closes it, and the window's keys work at once.
  testWidgets('a sheet opened by its URL: Esc closes it, and Alt+W closes '
      'the tab at once', (tester) async {
    final (app, id, _) = await todoTab(tester);
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/$id/edit'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id/edit');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    pageLosesFocus(tester);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos/$id');

    await altW(tester, app);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  testWidgets('a dialog answered with Cancel: the focus is back, and Alt+W '
      'closes the tab at once', (tester) async {
    final (app, id, _) = await todoTab(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.byTooltip('Delete'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/$id/delete');

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    pageLosesFocus(tester);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos/$id');

    await altW(tester, app);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });
}
