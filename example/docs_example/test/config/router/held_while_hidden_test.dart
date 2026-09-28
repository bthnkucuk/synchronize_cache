import 'package:docs_example/config/router/branch_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A child of an IndexedStack of routes that is not on screen keeps the
/// constraints it had when it was, and takes the new ones when it comes
/// back ([HeldWhileHidden]).
void main() {
  testWidgets('hidden, a child is not laid out again when the size changes; '
      'shown, it takes the size it is given', (tester) async {
    final layouts = <Size>[];
    final hidden = ValueNotifier(false);
    final height = ValueNotifier(400.0);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: ListenableBuilder(
            listenable: Listenable.merge([hidden, height]),
            builder: (context, _) => SizedBox(
              width: 320,
              height: height.value,
              child: HeldWhileHidden(
                hidden: hidden.value,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    layouts.add(constraints.biggest);
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(layouts, [const Size(320, 400)]);

    hidden.value = true;
    await tester.pump();
    height.value = 500;
    await tester.pump();
    expect(
      layouts,
      everyElement(const Size(320, 400)),
      reason: 'held while hidden',
    );
    expect(
      tester.getSize(find.byType(HeldWhileHidden)),
      const Size(320, 500),
      reason: 'the slot itself follows its parent',
    );

    hidden.value = false;
    await tester.pump();
    expect(layouts.last, const Size(320, 500));
  });
}
