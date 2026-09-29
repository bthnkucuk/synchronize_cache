import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:docs_example/features/docs/widgets/docs_toc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// A page of the docs, on a phone and on a desktop: the page itself, the
/// sidebar and contents where there is room for them, a jump to the heading
/// a URL names, and the next page at the bottom.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder inArticle(Finder finder) =>
      find.descendant(of: find.byType(DocArticle), matching: finder);

  // QA 2026-09-28 F2: the heading "ON THIS PAGE" was the node of the whole
  // docs page — the sidebar, the article and the contents inside it.
  testWidgets('"ON THIS PAGE" is a heading of its own — the contents\' '
      'title, not a node around the page', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs/database-tables');

    final heading = find.semantics.byLabel('ON THIS PAGE');
    expect(heading, findsOne);
    final node = heading.evaluate().single;
    expect(node, isSemantics(isHeader: true));
    expect(node.getSemanticsData().headingLevel, 2);
    expect(node.rect.height, lessThan(80), reason: 'a line, not the page');
    // The page's own headings are not inside it.
    var children = 0;
    node.visitChildren((_) {
      children++;
      return true;
    });
    expect(children, 0);

    await app.close(tester);
    semantics.dispose();
  });

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('on a ${screen.name}: the page, and its sidebar and '
        'contents where they fit', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/docs/database-tables', screen: screen);

      expect(tester.takeException(), isNull);
      expect(
        inArticle(find.text('Database and Tables', findRichText: true)),
        findsWidgets,
      );
      final desktop = screen == TestScreen.desktop;
      expect(find.byType(DocsSidebar), desktop ? findsOneWidget : findsNothing);
      expect(find.byType(DocsToc), desktop ? findsOneWidget : findsNothing);
      expect(
        find.byTooltip('Contents'),
        desktop ? findsNothing : findsOneWidget,
      );

      // The next page, at the bottom.
      final next = inArticle(find.text('NEXT'));
      await tester.scrollUntilVisible(
        next,
        1500,
        scrollable: inArticle(find.byType(Scrollable)).first,
        maxScrolls: 200,
      );
      await tester.pump(); // lays the page out where it was scrolled to
      await tester.tap(next);
      await app.settle(tester);
      expect(app.location.path, '/docs/simple-cache');
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });

    testWidgets('on a ${screen.name}, a URL with a heading opens the page '
        'there', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(
        tester,
        location: '/docs/sync-engine#users',
        screen: screen,
      );

      expect(app.location.toString(), '/docs/sync-engine#users');
      // The section is far down the page: only a jump builds it.
      final heading = inArticle(find.text('Users', findRichText: true));
      expect(heading, findsWidgets);
      final top = tester.getRect(heading.first).top;
      expect(top, inInclusiveRange(0, screen.size.height / 2));

      await app.close(tester);
    });
  }
}
