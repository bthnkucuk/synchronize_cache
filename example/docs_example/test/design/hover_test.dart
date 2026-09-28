import 'package:docs_example/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'harness.dart';
import 'window_fixtures.dart';

/// Hover never changes layout: a hovered row, a hovered item of the sidebar
/// or of the rail, takes a color or a wash and nothing else — no weight, no
/// outline, no padding, no text — so it keeps its size and nothing next to
/// it moves.
void main() {
  /// Moves a mouse over each of [items] in turn and checks after each move
  /// that every one of them is where it was.
  Future<void> hoverEach(WidgetTester tester, Finder items) async {
    final count = items.evaluate().length;
    expect(count, greaterThan(1));
    List<Rect> rects() => [
      for (var i = 0; i < count; i++) tester.getRect(items.at(i)),
    ];
    final before = rects();
    final mouse = await tester.createGesture(kind: .mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (var i = 0; i < count; i++) {
      await mouse.moveTo(before[i].center);
      await tester.pump(const Duration(milliseconds: 200));
      expect(rects(), before, reason: 'hovering item $i');
    }
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 200));
    expect(rects(), before, reason: 'hovering nothing');
  }

  testWidgets('list rows at 320 wide, long titles wrapping: a hovered row '
      'keeps its size and its neighbours stay', (tester) async {
    await pumpDesign(
      tester,
      Column(
        children: [
          for (final (index, title) in const [
            'Sync the outbox before the next pull',
            'A note whose title is long enough to wrap onto two lines',
            'Short',
          ].indexed)
            AppListRow(
              key: ValueKey(index),
              leading: const Icon(LucideIcons.circle),
              title: Text(title),
              subtitle: const Text('A subtitle that says a little more'),
              selected: index == 1,
              onTap: () {},
            ),
        ],
      ),
      size: narrowPhone,
    );
    await hoverEach(tester, find.byType(AppListRow));
  });

  for (final collapsed in [false, true]) {
    testWidgets('the window\'s sidebar ${collapsed ? 'as a rail' : 'open'}: '
        'a hovered item keeps its size and the others stay', (tester) async {
      await pumpDesign(
        tester,
        Align(
          alignment: .topLeft,
          child: SizedBox(
            height: 520,
            child: AppSidebar(
              sections: demoSections,
              selectedId: 'todos',
              onSelected: (_) {},
              collapsed: collapsed,
            ),
          ),
        ),
        size: desktop,
      );
      await hoverEach(
        tester,
        find.descendant(
          of: find.byType(AppSidebar),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && (widget.properties.button ?? false),
          ),
        ),
      );
    });
  }

  testWidgets('the window\'s bottom bar: a hovered item keeps its size and '
      'the others stay', (tester) async {
    await pumpDesign(
      tester,
      Align(
        alignment: .bottomCenter,
        child: AppWindowBottomBar(
          items: demoItems,
          selectedId: 'todos',
          onSelected: (_) {},
        ),
      ),
      size: phone,
    );
    await hoverEach(
      tester,
      find.descendant(
        of: find.byType(AppWindowBottomBar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && (widget.properties.button ?? false),
        ),
      ),
    );
  });
}
