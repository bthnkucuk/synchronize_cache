import 'package:docs_example/design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// `AppPager`: one page on screen, stepped with the arrows, a swipe or the
/// keyboard; it says where it is ("2 of 4", a square per page), the arrows
/// are disabled at the ends, and a screen reader hears one control that
/// increases and decreases. The page on screen is the caller's.
void main() {
  Widget pager({
    required int count,
    required ValueNotifier<int> index,
    bool autofocus = true,
  }) => ValueListenableBuilder<int>(
    valueListenable: index,
    builder: (context, value, _) => AppPager(
      count: count,
      index: value,
      itemLabel: 'Operation',
      autofocus: autofocus,
      onChanged: (next) => index.value = next,
      itemBuilder: (context, page) =>
          SizedBox(height: 200, child: Center(child: Text('Page ${page + 1}'))),
    ),
  );

  testWidgets('the arrows step through the pages and stop at the ends', (
    tester,
  ) async {
    final index = ValueNotifier(0);
    await pumpDesign(tester, pager(count: 3, index: index), scroll: true);

    expect(find.text('1 of 3'), findsOneWidget);
    expect(find.text('Page 1'), findsOneWidget);
    IconButton arrow(String tooltip) => tester.widget<IconButton>(
      find.descendant(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(arrow('Previous operation').onPressed, isNull);

    await tester.tap(find.byTooltip('Next operation'));
    await tester.pumpAndSettle();
    expect(index.value, 1);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);

    await tester.tap(find.byTooltip('Next operation'));
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);
    expect(arrow('Next operation').onPressed, isNull);
  });

  testWidgets('← and →, Home and End turn the pages from the keyboard', (
    tester,
  ) async {
    final index = ValueNotifier(0);
    await pumpDesign(tester, pager(count: 4, index: index), scroll: true);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(index.value, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(index.value, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(index.value, 3, reason: 'there is no fifth page');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(index.value, 0);
  });

  testWidgets('a swipe to the left turns to the next page, to the right to '
      'the previous one', (tester) async {
    final index = ValueNotifier(1);
    await pumpDesign(tester, pager(count: 3, index: index), scroll: true);

    await tester.fling(find.text('Page 2'), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(index.value, 2);
    await tester.fling(find.text('Page 3'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(index.value, 1);
  });

  testWidgets('a square per page up to twelve, and only the count past that', (
    tester,
  ) async {
    final index = ValueNotifier(0);
    await pumpDesign(tester, pager(count: 14, index: index), scroll: true);
    expect(find.text('1 of 14'), findsOneWidget);
    // Past twelve pages the squares would not fit: the words say it.
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Container && widget.constraints?.maxWidth == 8,
      ),
      findsNothing,
    );
  });

  testWidgets('a screen reader hears one control, which increases and '
      'decreases', (tester) async {
    final semantics = tester.ensureSemantics();
    final index = ValueNotifier(1);
    await pumpDesign(tester, pager(count: 3, index: index), scroll: true);

    final node = tester.getSemantics(find.bySemanticsLabel('Operation'));
    expect(node.value, '2 of 3');
    expect(node.increasedValue, '3 of 3');
    expect(node.decreasedValue, '1 of 3');
    tester.semantics.increase(find.semantics.byLabel('Operation'));
    await tester.pumpAndSettle();
    expect(index.value, 2);
    semantics.dispose();
  });

  testWidgets('at 320 wide with text at 1.5× nothing overflows', (
    tester,
  ) async {
    final index = ValueNotifier(0);
    await pumpDesign(
      tester,
      pager(count: 12, index: index),
      size: narrowPhone,
      textScale: 1.5,
      scroll: true,
    );
    expect(tester.takeException(), isNull);
  });
}
