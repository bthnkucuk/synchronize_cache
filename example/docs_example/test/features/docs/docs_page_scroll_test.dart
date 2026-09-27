import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Reading a docs page: one selection around its text, and a page whose
/// length is known before the reader scrolls through it.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('one selection area, around the text: the code blocks in it '
      'open none of their own, the head and the footer are left out', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs/quick-start');

    expect(find.byType(AppCodeBlock), findsWidgets);
    expect(find.byType(SelectableRegion, skipOffstage: false), findsOneWidget);
    final article = find.byType(DocArticle);
    expect(
      find.descendant(of: article, matching: find.byType(SelectionContainer)),
      findsWidgets,
    );
    // The way to the next page is not part of the selection.
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: article, matching: find.byType(Scrollable)).first,
        )
        .position;
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(
      SelectionContainer.maybeOf(tester.element(find.text('NEXT'))),
      isNull,
    );

    await app.close(tester);
  });

  testWidgets("the page's blocks are measured ahead of the reader: scrolled "
      'to its end, the page keeps the length it had', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs/quick-start');
    final scrollable = find
        .descendant(
          of: find.byType(DocArticle),
          matching: find.byType(Scrollable),
        )
        .first;
    ScrollPosition position() =>
        tester.state<ScrollableState>(scrollable).position;
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final length = position().maxScrollExtent;

    position().jumpTo(length);
    await tester.pump();
    await tester.pump();
    expect(position().maxScrollExtent, length);
    expect(position().pixels, length);

    await app.close(tester);
  });
}
