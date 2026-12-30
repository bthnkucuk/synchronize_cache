import 'dart:async';

import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// The focus contract with the accessibility tree on — what a screen reader
/// user, and anybody whose browser has the tree on, meets (QA round 3's
/// N13, N18, N19), driven the way the browser drives the app then
/// ([WebA11y]): a click focuses the element and taps it, and an element
/// with the browser's focus that goes takes the Flutter view's focus with
/// it.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<(TestApp, String)> todoPage(WidgetTester tester) async {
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
    return (app, todo.id);
  }

  /// Whether the keyboard's focus is in the route whose page is [name].
  bool focusIn(String name) {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null && ModalRoute.of(context)?.settings.name == name;
  }

  testWidgets('N19: the Edit sheet opened by a click takes the keyboard: the '
      'focus is in it, and Esc closes it', (tester) async {
    final web = WebA11y(tester);
    final (app, id) = await todoPage(tester);

    await web.click(
      find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.byTooltip('Edit'),
      ),
    );
    expect(app.location.path, '/app/todos/$id/edit');
    expect(focusIn('TodoEditSheet'), isTrue, reason: 'the sheet has the keys');

    await web.key(LogicalKeyboardKey.escape);
    expect(app.location.path, '/app/todos/$id', reason: 'Esc closed it');

    await app.close(tester);
    web.dispose();
  });

  for (final tree in [true, false]) {
    testWidgets('N13: after each of its buttons — Send now, Get changes, Sync '
        'now, Full resync — the sync panel keeps the keyboard, and Esc '
        'closes it (the tree ${tree ? 'on: a click' : 'off: Enter'})', (
      tester,
    ) async {
      final web = tree ? WebA11y(tester) : null;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/sync');
      await web?.settle();

      for (final action in [
        'Send now',
        'Get changes',
        'Sync now',
        'Full resync',
      ]) {
        final button = find.ancestor(
          of: find.text(action),
          matching: find.bySubtype<ButtonStyleButton>(),
        );
        // A run that lasts, as against a real server: the buttons show it,
        // and the one that had the focus cannot keep it.
        final server = Completer<void>();
        app.backend.hold = server.future;
        if (web != null) {
          await web.click(button);
        } else {
          Focus.of(
            tester.element(
              find.descendant(of: button, matching: find.text(action)),
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await app.settle(tester);
        }
        expect(
          focusIn('SyncPanelSheet'),
          isTrue,
          reason: 'while $action runs the keys are the panel\'s',
        );
        server.complete();
        app.backend.hold = null;
        await app.settleSync(tester);
        await (web?.settle() ?? app.settle(tester));
        expect(
          focusIn('SyncPanelSheet'),
          isTrue,
          reason: 'after $action the keys are the panel\'s',
        );
      }
      if (web != null) {
        await web.key(LogicalKeyboardKey.escape);
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle(tester);
      }
      expect(app.location.path, '/app/todos', reason: 'Esc closed the panel');

      await TestApp.letToastsGo(tester);
      await app.close(tester);
      web?.dispose();
    });
  }

  testWidgets('N18: Esc on the todo delete dialog gives the focus back to '
      'the Delete it was opened by', (tester) async {
    final web = WebA11y(tester);
    final (app, id) = await todoPage(tester);
    final delete = find.descendant(
      of: find.byType(TodoDetailView),
      matching: find.byTooltip('Delete'),
    );

    await web.click(delete);
    expect(app.location.path, '/app/todos/$id/delete');
    await web.key(LogicalKeyboardKey.escape);
    expect(app.location.path, '/app/todos/$id');

    final focus = FocusManager.instance.primaryFocus;
    expect(
      focus?.context == null
          ? null
          : find
                .ancestor(
                  of: find.byElementPredicate((e) => e == focus!.context),
                  matching: delete,
                )
                .evaluate()
                .isNotEmpty,
      isTrue,
      reason: 'the focus is back on Delete, not ${focus?.debugLabel}',
    );

    await app.close(tester);
    web.dispose();
  });

  testWidgets('N18: the focus is back on Delete also when the browser says '
      'a turn later that the dialog took the focus with it', (tester) async {
    final web = WebA11y(tester)..lossToldLater = true;
    final (app, id) = await todoPage(tester);
    final delete = find.descendant(
      of: find.byType(TodoDetailView),
      matching: find.byTooltip('Delete'),
    );

    await web.click(delete);
    expect(app.location.path, '/app/todos/$id/delete');
    await web.key(LogicalKeyboardKey.escape);
    expect(app.location.path, '/app/todos/$id');

    final focus = FocusManager.instance.primaryFocus;
    expect(
      focus?.context == null
          ? null
          : find
                .ancestor(
                  of: find.byElementPredicate((e) => e == focus!.context),
                  matching: delete,
                )
                .evaluate()
                .isNotEmpty,
      isTrue,
      reason: 'the focus is back on Delete, not ${focus?.debugLabel}',
    );

    await app.close(tester);
    web.dispose();
  });

  testWidgets('N18: Esc on /logs/clear gives the focus back to "Clear the '
      'log"', (tester) async {
    final web = WebA11y(tester);
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/logs');
    await web.settle();
    final clear = find.descendant(
      of: find.byType(LogsView),
      matching: find.byTooltip('Clear the log'),
    );

    await web.click(clear);
    expect(app.location.path, '/logs/clear');
    await web.key(LogicalKeyboardKey.escape);
    expect(app.location.path, '/logs');

    final focus = FocusManager.instance.primaryFocus;
    expect(
      focus?.context == null
          ? null
          : find
                .ancestor(
                  of: find.byElementPredicate((e) => e == focus!.context),
                  matching: clear,
                )
                .evaluate()
                .isNotEmpty,
      isTrue,
      reason: 'the focus is back on Clear the log, not ${focus?.debugLabel}',
    );

    await app.close(tester);
    web.dispose();
  });
}
