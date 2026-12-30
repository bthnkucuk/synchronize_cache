import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/harness.dart';

/// A page's outline in the docs' third column: hovered, or following the
/// reader from heading to heading, no heading changes its size and none
/// moves — the heading the reader is at is marked by its ink and its bar,
/// in the same type as the others.
void main() {
  final page = DocPage.parse(
    'outline',
    '# The outline\n\n'
        '## A heading long enough to wrap in the column of headings\n\ntext\n\n'
        '## Short\n\ntext\n\n'
        '### A third-level heading, indented, that wraps as well\n\ntext\n\n'
        '## Pushing and pulling changes between devices\n\ntext\n\n'
        '## End\n\ntext\n',
  );

  testWidgets('hovered, or with the reader moving through the page, the '
      'outline keeps every heading where it was', (tester) async {
    final route = DocsPageRoute(slug: 'outline');
    await pumpDesign(
      tester,
      Align(
        alignment: .topLeft,
        child: SizedBox(
          width: AppTokens.tocWidth,
          child: DocOutline(page: page, route: route, onSelect: (_) {}),
        ),
      ),
      size: desktop,
    );
    final links = find.descendant(
      of: find.byType(DocOutline),
      matching: find.byType(InkWell),
    );
    final count = links.evaluate().length;
    expect(count, page.outline.length);
    List<Rect> rects() => [
      for (var i = 0; i < count; i++) tester.getRect(links.at(i)),
    ];
    final before = rects();

    final mouse = await tester.createGesture(kind: .mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (var i = 0; i < count; i++) {
      await mouse.moveTo(before[i].center);
      await tester.pump(const Duration(milliseconds: 200));
      expect(rects(), before, reason: 'hovering heading $i');
    }

    for (final heading in page.outline) {
      route.reading.value = heading.anchor;
      await tester.pump();
      expect(rects(), before, reason: 'reading at ${heading.anchor}');
    }
  });
}
