import 'dart:io';

import 'package:docs_example/database/tables/todos.drift.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/design/src/components/masthead_action.dart'
    show AppMastheadFrame;
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../features/tables/tables_view_test.dart' show press, sendReadings;
import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// QA round 5's A11Y-2 — every visible text a node, every Tab stop an
/// element — surface by surface: the window's two pills (N35), a Tables
/// section (N37), and the form a text field left behind (N38).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<void> frames(WebA11y web, [int count = 30]) =>
      web.settle(frames: count, step: WebA11y.frame);

  bool focusIn<T extends Widget>() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<T>() !=
      null;

  // N35 (P3): "Signed in as qa-a" and the status pill were Tab stops the
  // browser's focus could not follow — Flutter's focus was on them (Enter
  // opened the menu, the panel), the browser's on the page's container: no
  // element for either, a screen reader heard nothing — and the status
  // pill's node had no tap.
  for (final told in LossTold.values) {
    testWidgets('N35: Tab onto the user pill and onto the status pill moves '
        'the browser\'s focus there; the status pill\'s node opens the sync '
        'panel, and Esc gives the focus back to it (${told.name})', (
      tester,
    ) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');
      await frames(web, 10);

      Future<void> tabInto<T extends Widget>() async {
        for (var i = 0; i < 40 && !focusIn<T>(); i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await frames(web, 2);
        }
        expect(focusIn<T>(), isTrue, reason: 'Tab reached the $T');
        await frames(web, 4);
      }

      await tabInto<UserPill>();
      expect(
        web.domFocusLabel,
        'Signed in as alice',
        reason: 'QA: the page\'s container kept the browser\'s focus',
      );

      await tabInto<AppStatusPill>();
      // The pill's node, reached from what it draws: the widget's first
      // render object is above it.
      final pill = find.descendant(
        of: find.byType(AppStatusPill),
        matching: find.byType(AppMastheadFrame),
      );
      expect(web.domFocus, web.nodeOf(pill));
      expect(web.domFocusLabel, tester.getSemantics(pill).label);

      expect(
        tester.getSemantics(pill),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
          isFocused: true,
        ),
      );
      // A click through the tree: the node's own focus and tap.
      await web.click(pill);
      await frames(web);
      expect(find.byType(SyncPanelView), findsOneWidget, reason: 'its tap');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(web, 60);
      expect(find.byType(SyncPanelView), findsNothing);
      expect(
        web.domFocus,
        web.nodeOf(pill),
        reason: 'back on the pill, not ${web.domFocusLabel ?? 'the body'}',
      );

      await TestApp.letToastsGo(tester);
      await app.close(tester);
      web.dispose();
    });
  }

  // N35's other half: "after the panel or the menu closes the focus goes
  // back to the pill in Flutter" — only. The menu shows through Flutter's
  // `RawMenuAnchor`, whose surface's element — the item with the focus —
  // goes as it closes: a view told of that parked Flutter's focus where no
  // key is heard, after the menu had given it back to the pill.
  for (final told in LossTold.values) {
    testWidgets('N35: the user menu opened from the pill by Enter closes back '
        'on it — Flutter\'s focus and the browser\'s (${told.name})', (
      tester,
    ) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');
      await frames(web, 10);
      for (var i = 0; i < 40 && !focusIn<UserPill>(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await frames(web, 2);
      }
      await frames(web, 4);
      final pill = web.domFocus;
      expect(web.domFocusLabel, 'Signed in as alice');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await frames(web);
      final surface = find.byKey(AppMenu.surfaceKey);
      expect(surface, findsOneWidget);
      // Open on its first item — and still there once the browser has said
      // what it says of the page's elements that moved as it came.
      var inMenu = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        inMenu = identical(e, tester.element(surface));
        return !inMenu;
      });
      expect(inMenu, isTrue, reason: 'Flutter\'s focus in the menu');
      expect(web.domFocus, isNotNull, reason: 'and the browser\'s');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(web, 60);
      expect(find.byKey(AppMenu.surfaceKey), findsNothing);
      expect(focusIn<UserPill>(), isTrue, reason: 'Flutter\'s focus');
      expect(
        web.domFocus,
        pill,
        reason:
            'the browser\'s, not ${web.domFocusLabel ?? 'the body'}\n'
            '${web.trace.where((line) => !line.startsWith('dom=')).join('\n')}',
      );

      await app.close(tester);
      web.dispose();
    });
  }

  // N40 (P3) and N43 (P4), UI-8: a menu opened by a click, a right-click or
  // a screen reader's activation (a DOM click: the tap alone, no press)
  // took the browser's focus off its trigger for good — the page's elements
  // move as the menu comes (`OverlayPortal`), the trigger's is blurred, and
  // a menu that left Flutter's focus on the trigger changed nothing the
  // engine would focus again: `BODY` while it was open, `BODY` or
  // `FLUTTER-VIEW` after Esc. And the rail's devices menu had no name.
  Finder inRail(String text) =>
      find.descendant(of: find.byType(AppNavRail), matching: find.text(text));
  final menus = [
    (
      'the user pill',
      // The pill's node, and a widget of its chip: the chip's focus is the
      // pill's.
      find.descendant(
        of: find.byType(UserPill),
        matching: find.byType(ActionChip),
      ),
      find.descendant(of: find.byType(UserPill), matching: find.text('alice')),
      'Users on Device A',
      ['a click', 'a right-click', 'a DOM click'],
    ),
    (
      'the tab strip\'s "+"',
      find.byTooltip('New…'),
      find.descendant(
        of: find.byTooltip('New…'),
        matching: find.byIcon(LucideIcons.plus),
      ),
      'New',
      ['a click', 'a right-click', 'a DOM click'],
    ),
    (
      'the rail\'s "App"',
      inRail('App'),
      inRail('App'),
      'Devices',
      ['a right-click', 'Shift+F10'],
    ),
  ];
  for (final (name, trigger, inside, label, ways) in menus) {
    for (final way in ways) {
      testWidgets('N40: $name\'s menu opened by $way has the browser\'s focus '
          'while it is open, and gives it back to $name after Esc; N43: the '
          'menu is called "$label" (told at once, a turn later, never)', (
        tester,
      ) async {
        final web = WebA11y(tester);
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: '/app/todos');
        await frames(web, 10);
        final problems = <String>[];
        for (final told in LossTold.values) {
          web.lossTold = told;
          switch (way) {
            case 'a click':
              await web.click(trigger);
            case 'a right-click':
              await web.rightClick(trigger);
            case 'a DOM click':
              await web.domClick(trigger);
            case 'Shift+F10':
              Focus.of(tester.element(inside)).requestFocus();
              await frames(web, 4);
              await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
              await tester.sendKeyEvent(LogicalKeyboardKey.f10);
              await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          }
          await frames(web);
          final menu = find.semantics.byPredicate(
            (node) => node.getSemanticsData().role == SemanticsRole.menu,
          );
          if (menu.evaluate().length != 1) {
            problems.add('${told.name}: no menu opened');
            break;
          }
          final menuNode = menu.evaluate().single;
          if (menuNode.label != label) {
            problems.add(
              '${told.name}: the menu is called "${menuNode.label}"',
            );
          }
          if (!web.domFocusIn(menuNode.id)) {
            problems.add(
              '${told.name}: while it is open, the browser\'s focus is on '
              '${web.domFocusLabel ?? web.domFocus ?? 'the body'}',
            );
          }

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await frames(web, 60);
          if (find.byKey(AppMenu.surfaceKey).evaluate().isNotEmpty) {
            problems.add('${told.name}: Esc did not close it');
            break;
          }
          final back = Focus.of(tester.element(inside));
          if (!back.hasPrimaryFocus) {
            problems.add(
              '${told.name}: after Esc, Flutter\'s focus is on '
              '${FocusManager.instance.primaryFocus}',
            );
          }
          if (web.domFocus != web.nodeOf(trigger)) {
            problems.add(
              '${told.name}: after Esc, the browser\'s focus is on '
              '${web.domFocusLabel ?? web.domFocus ?? 'the body'}',
            );
          }
        }
        expect(problems, isEmpty, reason: problems.join('\n'));

        await app.close(tester);
        web.dispose();
      });
    }
  }

  // N39 (P3): the sync chip of every todo and note row was a Tab stop the
  // browser's focus could not follow — Flutter's ring on "Synced", the
  // browser's focus left on the row's checkbox — and after the item's story,
  // which the chip opens, the page had no element to give the focus back
  // to (`FLUTTER-VIEW`): the chip's node, `excludeSemantics` over its ink
  // well, carried none of its focus. N35's pattern (A11Y-3).
  for (final told in LossTold.values) {
    testWidgets('N39: Tab onto a row\'s sync chip moves the browser\'s focus '
        'there; Enter opens the item\'s story, and Esc gives the focus back '
        'to the chip (${told.name})', (tester) async {
      final web = WebA11y(tester)..lossTold = told;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(
        tester,
        location: '/app/todos',
        seed: (session) => session.db
            .into(session.db.todos)
            .insert(
              Todo(
                id: 'chip-todo',
                userId: 'alice',
                title: 'alpha',
                updatedAt: DateTime.utc(2026, 9, 29, 10),
              ).toInsertable(),
            ),
      );
      await frames(web, 10);
      for (var i = 0; i < 40 && !focusIn<AppStatusChip>(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await frames(web, 2);
      }
      expect(focusIn<AppStatusChip>(), isTrue, reason: 'Tab reached the chip');
      await frames(web, 4);
      final chip = find.byType(AppStatusChip);
      expect(
        web.domFocus,
        web.nodeOf(chip),
        reason:
            'QA: the browser\'s focus stayed on '
            '${web.domFocusLabel ?? 'the body'}',
      );
      expect(
        tester.getSemantics(chip),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
          isFocused: true,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await frames(web);
      expect(app.location.path, '/app/todos/chip-todo/sync');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(web, 60);
      expect(app.location.path, '/app/todos');
      expect(focusIn<AppStatusChip>(), isTrue, reason: 'Flutter\'s focus');
      expect(
        web.domFocus,
        web.nodeOf(chip),
        reason:
            'back on the chip, not ${web.domFocusLabel ?? 'the body'}\n'
            '${web.trace.where((line) => !line.startsWith('dom=')).join('\n')}',
      );

      await TestApp.letToastsGo(tester);
      await app.close(tester);
      web.dispose();
    });
  }

  // N37 (P3): every section of /app/tables was one `<header>` landmark whose
  // name was the whole section, ~1,500 characters — the name, the sentence,
  // the notes, every row's title and stamps: the heading's
  // `Semantics(header: true)` had no `container`, and nothing below formed
  // a node.
  testWidgets('N37: a Tables section is a group: its heading a node with the '
      'table\'s name, each row a node of its own with its title, the notes '
      'readable', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/tables?table=readings');
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    await press(tester, app, find.text('Add 20, two out of range'));
    await sendReadings(tester, app);
    await app.settleSync(tester);

    List<SemanticsNode> nodes(bool Function(SemanticsData data) test) => find
        .semantics
        .byPredicate((node) => test(node.getSemanticsData()))
        .evaluate()
        .toList();

    final headings = nodes(
      (data) =>
          data.flagsCollection.isHeader && data.label.startsWith('readings'),
    );
    expect(headings, hasLength(1), reason: 'one heading for the readings');
    expect(
      headings.single.label,
      matches(RegExp(r'^readings\s+20$')),
      reason: 'the name and the count, not the section',
    );

    final rows = tester
        .widgetList<AppTableRow>(find.byType(AppTableRow))
        .map((row) => row.title)
        .toList();
    expect(rows, isNotEmpty);
    // Each row a node — two readings out of range read the same.
    for (final title in rows.toSet()) {
      final row = nodes((data) => data.label.startsWith(title));
      expect(
        row,
        hasLength(rows.where((other) => other == title).length),
        reason: '"$title": a node per row',
      );
      for (final node in row) {
        expect(node.getSemanticsData().flagsCollection.isHeader, isFalse);
        expect(node.label, isNot(contains('Measurements')));
      }
    }
    expect(
      nodes(
        (data) =>
            !data.flagsCollection.isHeader &&
            data.label.contains('2 REFUSED — FIX AND RETRY'),
      ),
      hasLength(1),
      reason: 'N32\'s note, readable as text',
    );
    expect(
      nodes((data) => data.label.length > 600),
      isEmpty,
      reason: 'no node reads a whole section',
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
    semantics.dispose();
  });

  // N38 (P4): the last value of a text field — a cancelled one too — stayed
  // in a hidden `<form>` with a submit input, which the tree exposed above
  // the page's heading. The web engine builds that form for a field whose
  // configuration asks for autofill, and keeps it until the autofill
  // context is finished; a `TextField` asks for it unless its hints are
  // null.
  testWidgets('N38: a text field asks the browser for no autofill form — '
      'none is left behind with its value and a Submit', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/new');
    await app.settle(tester);

    await tester.tap(find.widgetWithText(TextField, 'Title'));
    await tester.pump();
    final configurations = [
      for (final call in tester.testTextInput.log)
        if (call.method == 'TextInput.setClient')
          (call.arguments as List<Object?>)[1]! as Map<Object?, Object?>,
    ];
    expect(configurations, isNotEmpty);
    expect(
      configurations.last['autofill'],
      isNull,
      reason: 'with it the engine builds a form, and keeps it',
    );

    await app.close(tester);
  });

  test('N38: every text field of lib asks for no autofill '
      '(`autofillHints: null`)', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      final source = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final call in RegExp(
        r'(?<![A-Za-z_.])(TextField|TextFormField)\(',
      ).allMatches(source)) {
        final line = '\n'.allMatches(source.substring(0, call.start)).length;
        if (!_arguments(source, call.end).contains('autofillHints: null')) {
          found.add('$path:${line + 1}');
        }
      }
    }
    expect(found, isEmpty);
  });
}

/// The text of the argument list that starts at [start] in [source].
String _arguments(String source, int start) {
  var depth = 0;
  for (var i = start; i < source.length; i++) {
    final char = source[i];
    if ('([{'.contains(char)) depth++;
    if (')]}'.contains(char)) {
      if (depth == 0) return source.substring(start, i);
      depth--;
    }
  }
  return source.substring(start);
}
