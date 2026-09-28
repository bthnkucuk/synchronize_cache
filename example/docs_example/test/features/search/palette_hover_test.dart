import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The search palette's answers under the pointer: hovering an answer makes
/// it the active one — the ↵ keycap moves to it — and no answer changes its
/// size or its place, whatever the length of its title.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());
  tearDown(SearchRoute.forgetLast);

  testWidgets('hovering the answers one after another moves none of them', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    // Titles of every length around where a line of the palette wraps: one
    // of them fits beside the keycap's room only just, or not at all.
    for (var length = 31; length <= 38; length++) {
      await TestApp.drive(
        tester,
        app.settings.rememberSearch('${'w' * (length - 3)} $length'),
      );
    }
    await app.pump(tester, location: '/');
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);
    expect(find.text('Recent searches'), findsOneWidget);

    final rows = find.descendant(
      of: find.byType(AppPalette),
      matching: find.byType(AppListRow),
    );
    final count = rows.evaluate().length;
    expect(count, greaterThanOrEqualTo(8));
    List<Rect> rects() => [
      for (var i = 0; i < count; i++) tester.getRect(rows.at(i)),
    ];
    final before = rects();

    final mouse = await tester.createGesture(kind: .mouse);
    await mouse.addPointer(location: before.first.center);
    addTearDown(mouse.removePointer);
    for (var i = 0; i < count; i++) {
      await mouse.moveTo(before[i].center);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<AppListRow>(rows.at(i)).selected,
        isTrue,
        reason: 'the answer under the pointer is the active one',
      );
      expect(rects(), before, reason: 'hovering answer $i');
    }

    await app.close(tester);
  });
}
