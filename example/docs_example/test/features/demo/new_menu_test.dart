import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/new_sheet_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The tab strip's "+" (the user, 2026-09-29: "sekme şeridinin en
/// sağındaki artı butonu hep todo ekle diyor; onu da base_menu ile
/// seçtirecek şekilde yapabiliriz"): a menu of what can be made — a todo, a
/// note, a device — next to the "+" on a tablet or a desktop, the sheet
/// `/app/new` on a phone. The section on screen puts its own kind first; a
/// tap never makes anything by itself.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  final surface = find.byKey(AppMenu.surfaceKey);
  Finder inMenu(String text) =>
      find.descendant(of: surface, matching: find.text(text));

  /// The labels of the menu's items, top to bottom.
  List<String> items(WidgetTester tester) {
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: surface, matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .where((label) => label.startsWith('New'))
        .toList();
    return texts;
  }

  testWidgets('on Todos: the "+" opens the menu — New todo first, New note, '
      'New device — and New todo opens its sheet', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    await tester.tap(find.byTooltip('New…'));
    await app.settle(tester);
    expect(surface, findsOneWidget);
    expect(items(tester), ['New todo', 'New note', 'New device']);
    expect(inMenu('Device B'), findsOneWidget);
    // The menu has no URL of its own.
    expect(app.location.path, '/app/todos');

    await tester.tap(inMenu('New todo'));
    await app.settle(tester);
    expect(surface, findsNothing);
    expect(app.location.path, '/app/todos/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoNewSheetRoute(),
    ]);

    await app.close(tester);
  });

  testWidgets('on Notes: a tap still opens the menu — never a todo by '
      'itself — with New note first; the keyboard picks it with Enter, '
      'Enter', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes');

    await tester.tap(find.byTooltip('New…'));
    await app.settle(tester);
    expect(items(tester), ['New note', 'New todo', 'New device']);
    expect(app.location.path, '/app/notes');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    expect(surface, findsNothing);

    final plus = Focus.of(
      tester.element(
        find.descendant(
          of: find.byTooltip('New…'),
          matching: find.byType(Icon),
        ),
      ),
    );
    plus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    expect(surface, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    expect(app.location.path, '/app/notes/new');
    expect(app.coordinator.module.demoPath.activeRoute, NoteNewSheetRoute());

    await app.close(tester);
  });

  testWidgets('"New device" opens the next device\'s window beside this one', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    await tester.tap(find.byTooltip('New…'));
    await app.settle(tester);
    await tester.tap(inMenu('New device'));
    await app.settle(tester);

    expect(app.coordinator.module.windows.all.map((w) => w.id), ['A', 'B']);
    expect(app.coordinator.module.windows.focused.id, 'B');

    await app.close(tester);
  });

  testWidgets('on a phone the "+" opens the sheet route /app/new: the same '
      'entries as rows; a pick closes it and opens what it names', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    await tester.tap(find.byTooltip('New…'));
    await app.settle(tester);
    expect(surface, findsNothing);
    expect(app.location.path, '/app/new');
    expect(app.coordinator.module.demoPath.activeRoute, NewSheetRoute());
    final rows = find.byType(AppListRow);
    expect(
      [
        for (final row in tester.widgetList<AppListRow>(rows))
          ((row.title as Text?)?.data ?? ''),
      ],
      ['New note', 'New todo', 'New device'],
    );

    await tester.tap(find.widgetWithText(AppListRow, 'New note'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/notes/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      NoteNewSheetRoute(),
    ]);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('/app/new opened by its URL lies over the first tab', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/new', screen: TestScreen.phone);

    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      NewSheetRoute(),
    ]);
    expect(DemoWindowFinder.activeId(tester), '/app/todos');
    expect(find.widgetWithText(AppListRow, 'New todo'), findsOneWidget);

    await app.close(tester);
  });
}
