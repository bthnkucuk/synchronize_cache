import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// A focus ring never rebuilds what it is drawn over. The design's rings
/// were a `Container`'s foreground decoration, null while not focused — and
/// a `Container` with one builds a widget more: everything under it was
/// built anew as the ring came, the control that had just taken the focus
/// with it. The focus was lost at once, and the ring stayed drawn over a
/// control that no longer had it (QA round 4, N18: the delete dialog opened
/// by a row's Delete and a log line's sheet gave the focus back to nothing;
/// N19: a ring left on the sidebar's "Todos" under the sheet).
void main() {
  /// The focus node of the control around [finder] — its `Focus`.
  FocusNode focusOf(WidgetTester tester, Finder finder) =>
      Focus.of(tester.element(finder));

  Future<void> expectKept(
    WidgetTester tester,
    Finder control, {
    required String what,
  }) async {
    final node = focusOf(tester, control)..requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(node.hasPrimaryFocus, isTrue, reason: '$what keeps the focus');
    expect(
      focusOf(tester, control),
      same(node),
      reason: '$what is the same control, not one built anew',
    );
  }

  testWidgets('a list row: its Delete, and the row itself, keep the focus '
      'the ring shows', (tester) async {
    await pumpDesign(
      tester,
      AppListRow(
        title: const Text('Keys'),
        onTap: () {},
        trailing: AppIconButton(
          tooltip: 'Delete',
          icon: const Icon(LucideIcons.trash2),
          onPressed: () {},
        ),
      ),
    );
    await expectKept(tester, find.byIcon(LucideIcons.trash2), what: 'Delete');
    await expectKept(tester, find.text('Keys'), what: 'the row');
  });

  testWidgets('an interactive card: a button inside it, and the card, keep '
      'the focus', (tester) async {
    await pumpDesign(
      tester,
      AppCard(
        onTap: () {},
        semanticLabel: 'A card',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('On the card'),
            FilledButton(onPressed: () {}, child: const Text('Inside')),
          ],
        ),
      ),
    );
    await expectKept(tester, find.text('Inside'), what: 'the button inside');
    await expectKept(tester, find.text('On the card'), what: 'the card');
  });
}
