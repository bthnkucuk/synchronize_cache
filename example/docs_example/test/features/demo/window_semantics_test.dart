import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// What a screen reader finds in the demo's window (QA 2026-09-28 #7, #8).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('the user pill is a button — "Signed in as alice", no '
      'checkbox — that opens the users menu next to it on a desktop, and '
      'the user sheet on a phone', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    // The pill's own node — under the menu's anchor, which has none.
    expect(
      tester.getSemantics(
        find.descendant(
          of: find.byType(UserPill),
          matching: find.byType(ActionChip),
        ),
      ),
      isSemantics(
        label: 'Signed in as alice',
        isButton: true,
        hasCheckedState: false,
        hasTapAction: true,
      ),
    );
    // Nothing else of the chip is read: neither its tooltip nor its name
    // a second time.
    expect(find.bySemanticsLabel('alice'), findsNothing);

    tester.semantics.tap(find.semantics.byLabel('Signed in as alice'));
    await app.settle(tester);
    // A desktop: the menu, anchored — no route, no URL of its own.
    expect(find.byKey(AppMenu.surfaceKey), findsOneWidget);
    expect(app.location.path, '/app/todos');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    expect(find.byKey(AppMenu.surfaceKey), findsNothing);

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets('on a phone the pill is the user\'s icon, a button that opens '
      'the user sheet', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    expect(
      tester.getSemantics(
        find.descendant(
          of: find.byType(UserPill),
          matching: find.byType(IconButton),
        ),
      ),
      isSemantics(
        label: 'Signed in as alice',
        isButton: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Signed in as alice'));
    await app.settle(tester);
    expect(app.location.path, '/app/user');
    expect(app.coordinator.module.demoPath.activeRoute, isA<UserSheetRoute>());
    expect(find.byKey(AppMenu.surfaceKey), findsNothing);

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("a tab that is not on screen is not read: on every tab but "
      'Todos nothing is called "New todo" — the tab strip\'s + is "New…", '
      'a menu (QA round 1 #7)', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    /// The nodes a screen reader names "New todo" — by their label, or by
    /// their tooltip, which the web reads as the name.
    List<SemanticsNode> newTodos() => find.semantics
        .byPredicate((node) {
          final data = node.getSemanticsData();
          return data.label == 'New todo' || data.tooltip == 'New todo';
        })
        .evaluate()
        .toList();

    // On the Todos tab: the list's own.
    expect(newTodos(), isNotEmpty);

    for (final section in ['Notes', 'Search', 'Lab', 'Sync log', 'Tables']) {
      await tester.tap(DemoWindowFinder.section(section));
      await app.settle(tester);
      expect(newTodos(), isEmpty, reason: section);
      expect(
        tester.getSemantics(find.byTooltip('New…')),
        isSemantics(tooltip: 'New…', isButton: true),
        reason: 'the tab strip\'s + on $section',
      );
      // The empty Todos list, hidden, is not read.
      expect(find.bySemanticsLabel('No todos yet'), findsNothing);
    }

    await app.close(tester);
    semantics.dispose();
  });

  // QA 2026-09-28 F24: with the accessibility tree on, a click on an item
  // tab's × landed on the tab's node and selected the tab.
  testWidgets("an item tab's × is a button of its own — \"Close Keys\" — "
      'that closes the tab', (tester) async {
    final semantics = tester.ensureSemantics();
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

    final close = find.semantics.byLabel('Close Keys');
    expect(close, findsOne);
    expect(
      close.evaluate().single,
      isSemantics(isButton: true, hasTapAction: true),
    );
    // Its own node, the size of the × — not the tab's.
    expect(close.evaluate().single.rect.width, AppTokens.minTarget);

    tester.semantics.tap(close);
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(find.semantics.byLabel('Close Keys'), findsNothing);

    await app.close(tester);
    semantics.dispose();
  });

  // QA 2026-09-28 F7: on a todo's page the chip row was one button — the
  // chip and the priority stamp — that did nothing when activated, and the
  // checkbox had no name.
  testWidgets("on a todo's page the sync chip is a button of its own that "
      'opens "What happens next?"; the checkbox is called Done', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Chip', priority: 2),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}'),
      ),
    );
    await app.settle(tester);

    final chip = find.semantics.byLabel('Only on this device');
    expect(chip, findsOne);
    final node = chip.evaluate().single;
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.label, isNot(contains('Priority')));
    expect(find.semantics.byLabel('Done'), findsOne);

    tester.semantics.tap(chip);
    await app.settle(tester);
    expect(app.location.path, '/app/todos/${todo.id}/sync');

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("a note's row reads its title and its body apart", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes');
    await TestApp.drive(
      tester,
      app.session.value.session!.notes.create(
        title: 'qa-a note one',
        body: 'qa body text',
      ),
    );
    await app.settle(tester);

    final row = tester.getSemantics(find.text('qa-a note one'));
    // One line each — the web reads them with a pause between.
    // The chip after them is a node of its own (F7).
    expect(row.label, startsWith('qa-a note one\nqa body text'));

    await app.close(tester);
    semantics.dispose();
  });
}
