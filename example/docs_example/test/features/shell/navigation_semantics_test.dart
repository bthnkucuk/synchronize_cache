import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:docs_example/features/docs/widgets/docs_toc.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// What a screen reader finds of the site's navigation on a desktop: the
/// rail's sections, the docs' pages, the page's headings and its table of
/// contents — each a node of its own, with its role and whether it is the
/// selected one, as the phone's bottom bar already had (QA 2026-09-28 #4).
///
/// A navigator's page lies over a modal barrier, which drops what was
/// painted before it in the same semantics container: the rail next to a
/// section's navigator, the docs' sidebar next to the pages'.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> opened(WidgetTester tester, String location) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: location);
    await tester.pump(const Duration(seconds: 1));
    return app;
  }

  SemanticsData semanticsOf(WidgetTester tester, Finder finder) =>
      tester.getSemantics(finder).getSemanticsData();

  Finder inRail(String label) =>
      find.descendant(of: find.byType(AppNavRail), matching: find.text(label));

  testWidgets("the rail's sections are buttons, the section on screen "
      'selected', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await opened(tester, '/docs/sync-engine');

    for (final (label, selected) in [
      ('Home', false),
      ('Docs', true),
      ('App', false),
      ('Logs', false),
    ]) {
      expect(
        tester.getSemantics(inRail(label)),
        isSemantics(
          label:
              '$label\nTab ${['Home', 'Docs', 'App', 'Logs'].indexOf(label) + 1} of 4',
          isButton: true,
          isSelected: selected,
          hasTapAction: true,
        ),
        reason: label,
      );
    }

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("the docs' pages are buttons, the page on screen selected; "
      'the groups are headings', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await opened(tester, '/docs/sync-engine');
    Finder inSidebar(String text) => find.descendant(
      of: find.byType(DocsSidebar),
      matching: find.text(text),
    );

    expect(
      tester.getSemantics(inSidebar('Quick Start')),
      isSemantics(
        label: 'Quick Start',
        isButton: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(inSidebar('SyncEngine Lifecycle')),
      isSemantics(isButton: true, isSelected: true),
    );
    final group = semanticsOf(tester, inSidebar('GETTING STARTED'));
    expect(group.flagsCollection.isHeader, isTrue);
    expect(group.headingLevel, 2);

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("the page's headings are headings, at their level; its table "
      'of contents is a heading and a list of buttons', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await opened(tester, '/docs/sync-engine');
    Finder inArticle(String text) => find.descendant(
      of: find.byType(DocArticle),
      matching: find.text(text, findRichText: true),
    );
    Finder inToc(String text) =>
        find.descendant(of: find.byType(DocsToc), matching: find.text(text));

    final title = semanticsOf(
      tester,
      inArticle('SyncEngine: Lifecycle and Services'),
    );
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 1);
    final section = semanticsOf(tester, inArticle('Overview'));
    expect(section.flagsCollection.isHeader, isTrue);
    expect(section.headingLevel, 2);

    final toc = semanticsOf(tester, inToc('ON THIS PAGE'));
    expect(toc.flagsCollection.isHeader, isTrue);
    expect(toc.headingLevel, 2);
    expect(
      tester.getSemantics(inToc('Lifecycle')),
      isSemantics(isButton: true, hasTapAction: true),
    );

    await app.close(tester);
    semantics.dispose();
  });
}
