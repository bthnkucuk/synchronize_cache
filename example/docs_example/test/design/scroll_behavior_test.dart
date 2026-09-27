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
    Duration timeStamp = Duration.zero,
  }) async {
    final pointer = TestPointer(1, kind);
    await tester.sendEventToBinding(pointer.hover(at, timeStamp: timeStamp));
    await tester.sendEventToBinding(
      pointer.scroll(Offset(0, dy), timeStamp: timeStamp),
    );
  }

  /// A clock for the steps of one test, far from any other test's steps:
  /// the wheel's cadence is read from their time stamps.
  var clock = Duration.zero;
  setUp(() => clock += const Duration(minutes: 1));
  Duration at(int milliseconds) => clock + Duration(milliseconds: milliseconds);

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

  testWidgets('a wheel spun fast glides on without stopping between its '
      'steps, and never jumps ahead of the speed it has', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpDesign(
      tester,
      list(controller: controller),
      reducedMotion: false,
    );

    // Ten notches of 100 px, 30 ms apart, seen at 60 frames a second.
    const frame = Duration(microseconds: 16667);
    final notches = [for (var i = 0; i < 10; i++) 5 + 30 * i];
    final moved = <double>[];
    var last = controller.offset;
    for (var elapsed = Duration.zero; moved.length < 40; elapsed += frame) {
      while (notches.isNotEmpty &&
          Duration(milliseconds: notches.first) <= elapsed) {
        await wheel(
          tester,
          const Offset(200, 300),
          100,
          timeStamp: at(notches.removeAt(0)),
        );
      }
      await tester.pump(frame);
      moved.add(controller.offset - last);
      last = controller.offset;
    }
    await tester.pumpAndSettle();
    expect(controller.offset, 1000);

    final start = moved.indexWhere((step) => step > 0);
    final spin = moved.sublist(start, 20);
    debugPrint(
      'A fast wheel, px per frame: '
      '${moved.map((step) => step.round()).join(' ')}',
    );
    expect(spin, everyElement(greaterThan(0)), reason: 'never stops');
    for (var i = 1; i < spin.length; i++) {
      expect(
        spin[i],
        lessThanOrEqualTo(spin[i - 1] * 1.25),
        reason: 'frame ${start + i}: ${spin[i - 1]} → ${spin[i]}',
      );
    }
  });

  testWidgets('while a step glides, a click and a hover reach what is under '
      'the pointer', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final tapped = <int>[];
    final hovered = <int>{};
    await pumpDesign(
      tester,
      ListView.builder(
        controller: controller,
        itemCount: rows,
        itemExtent: rowHeight,
        itemBuilder: (context, index) => MouseRegion(
          onEnter: (_) => hovered.add(index),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => tapped.add(index),
            child: Text('Row $index'),
          ),
        ),
      ),
      reducedMotion: false,
    );

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      mouse.hover(const Offset(200, 300), timeStamp: at(0)),
    );
    await tester.sendEventToBinding(
      mouse.scroll(const Offset(0, 400), timeStamp: at(0)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.offset, inExclusiveRange(0, 400), reason: 'gliding');

    hovered.clear();
    await tester.sendEventToBinding(mouse.hover(const Offset(200, 100)));
    await tester.pump(const Duration(milliseconds: 16));
    expect(hovered, isNotEmpty, reason: 'a hover during the glide');

    await tester.sendEventToBinding(mouse.down(const Offset(200, 120)));
    await tester.sendEventToBinding(mouse.up());
    await tester.pump(const Duration(milliseconds: 16));
    expect(tapped, hasLength(1), reason: 'a click during the glide');
    expect(controller.offset, lessThan(400), reason: 'still gliding');

    await tester.pumpAndSettle();
    expect(controller.offset, 400, reason: 'the click did not stop it');
  });

  group('a trackpad that the browser reports as a mouse', () {
    // Firefox tells no trackpad from a wheel: both come as a mouse's
    // scroll steps. A trackpad sends one every frame, each of another
    // size, most of them small, and goes on while its momentum dies out.
    const swipe = <double>[3, 8, 14, 22, 30, 36, 33, 27, 20, 12, 6, 2, 1];

    testWidgets('lands every step in the frame it came in', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpDesign(
        tester,
        list(controller: controller),
        reducedMotion: false,
      );

      var sum = 0.0;
      for (final (index, step) in swipe.indexed) {
        await wheel(
          tester,
          const Offset(200, 300),
          step,
          timeStamp: at(16 * index),
        );
        await tester.pump(const Duration(milliseconds: 16));
        sum += step;
        expect(controller.offset, sum, reason: 'step $index ($step px)');
      }
    });

    testWidgets("a wheel's notches still glide, one by one or spun fast — "
        'equal steps, or whole multiples of one', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpDesign(
        tester,
        list(controller: controller),
        reducedMotion: false,
      );

      // After a trackpad's swipe, and a pause.
      for (final (index, step) in swipe.indexed) {
        await wheel(
          tester,
          const Offset(200, 300),
          step,
          timeStamp: at(16 * index),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      var expected = controller.offset;

      Future<void> notch(int time, double step) async {
        await wheel(tester, const Offset(200, 300), step, timeStamp: at(time));
        await tester.pump();
        expected += step;
        expect(controller.offset, lessThan(expected), reason: 'glides');
      }

      // One notch at a time: Firefox's three lines.
      await notch(1000, 57);
      await tester.pumpAndSettle();
      await notch(1400, 57);
      await tester.pumpAndSettle();
      expect(controller.offset, expected);

      // Spun fast, with two notches merged into one event once.
      await notch(2000, 57);
      await tester.pump(const Duration(milliseconds: 20));
      await notch(2020, 57);
      await tester.pump(const Duration(milliseconds: 20));
      await notch(2040, 114);
      await tester.pumpAndSettle();
      expect(controller.offset, expected);
    });

    testWidgets('a step too small to be a notch lands at once', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpDesign(
        tester,
        list(controller: controller),
        reducedMotion: false,
      );

      await wheel(tester, const Offset(200, 300), 12, timeStamp: at(0));
      await tester.pump();
      expect(controller.offset, 12);
    });
  });
}
