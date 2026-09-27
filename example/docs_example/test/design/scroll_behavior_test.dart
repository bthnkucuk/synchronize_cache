import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// `AppScrollBehavior`: a step of a mouse wheel glides instead of jumping;
/// everything else scrolls the way Flutter scrolls it.
void main() {
  const rows = 200;
  const rowHeight = 40.0;

  Widget list({ScrollController? controller, double? height}) => SizedBox(
    height: height,
    child: ListView.builder(
      controller: controller,
      itemCount: rows,
      itemExtent: rowHeight,
      itemBuilder: (context, index) => Text('Row $index'),
    ),
  );

  Future<void> wheel(
    WidgetTester tester,
    Offset at,
    double dy, {
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    final pointer = TestPointer(1, kind);
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
  }

  testWidgets('a wheel step glides: it is not there in the frame it came in, '
      'and is there once the glide is over', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpDesign(
      tester,
      list(controller: controller),
      reducedMotion: false,
    );

    await wheel(tester, const Offset(200, 300), 120);
    await tester.pump();
    expect(controller.offset, lessThan(120));
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.offset, greaterThan(0));
    expect(controller.offset, lessThan(120));
    await tester.pump(AppScrollBehavior.wheelDuration);
    await tester.pump();
    expect(controller.offset, 120);
  });

  testWidgets('steps that come while it glides add up, and the glide stops '
      'at the end of the content', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpDesign(
      tester,
      list(controller: controller),
      reducedMotion: false,
    );

    await wheel(tester, const Offset(200, 300), 100);
    await tester.pump(const Duration(milliseconds: 50));
    await wheel(tester, const Offset(200, 300), 100);
    await tester.pump(const Duration(milliseconds: 50));
    await wheel(tester, const Offset(200, 300), 100);
    await tester.pumpAndSettle();
    expect(controller.offset, 300);

    final end = controller.position.maxScrollExtent;
    controller.jumpTo(end - 50);
    await tester.pump();
    await wheel(tester, const Offset(200, 300), 400);
    await tester.pumpAndSettle();
    expect(controller.offset, end);
  });

  testWidgets('a trackpad, Shift with the wheel and reduced motion are '
      "Flutter's: the step lands in the frame it came in", (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpDesign(
      tester,
      list(controller: controller),
      reducedMotion: false,
    );

    await wheel(
      tester,
      const Offset(200, 300),
      80,
      kind: PointerDeviceKind.trackpad,
    );
    await tester.pump();
    expect(controller.offset, 80);

    // Shift turns the wheel sideways: a vertical list does not move.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await wheel(tester, const Offset(200, 300), 80);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.offset, 80);

    await pumpDesign(tester, list(controller: controller));
    await wheel(tester, const Offset(200, 300), 40);
    await tester.pump();
    expect(controller.offset, 120);
  });

  testWidgets('over nested lists, the innermost that moves takes the step; '
      'at its end, the one around it', (tester) async {
    final outer = ScrollController();
    final inner = ScrollController();
    addTearDown(outer.dispose);
    addTearDown(inner.dispose);
    await pumpDesign(
      tester,
      ListView(
        controller: outer,
        children: [
          list(controller: inner, height: 200),
          for (var i = 0; i < 40; i++)
            SizedBox(height: rowHeight, child: Text('Outer $i')),
        ],
      ),
      reducedMotion: false,
    );

    await wheel(tester, const Offset(200, 100), 100);
    await tester.pumpAndSettle();
    expect(inner.offset, 100);
    expect(outer.offset, 0);

    inner.jumpTo(inner.position.maxScrollExtent);
    await tester.pump();
    await wheel(tester, const Offset(200, 100), 100);
    await tester.pumpAndSettle();
    expect(outer.offset, 100);
  });
}
